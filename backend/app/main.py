"""Caregiver backend.

Two audiences:
- The app on her device: fetches the profile and uploads the conversation log (bearer token).
- The caregiver: a small dashboard to read the timeline and edit the profile (password).

The backend never receives audio and runs no models.
"""

import hmac
import os
from collections import OrderedDict
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse
from zoneinfo import ZoneInfo

from fastapi import Depends, FastAPI, Header, HTTPException, Request, Response
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from fastapi.templating import Jinja2Templates
from pydantic import ValidationError

from .db import Database
from .models import LogBatch, Profile

HERE = Path(__file__).parent
REPO_SEED = HERE.parent.parent / "App" / "Resources" / "profile.da.json"
WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
SOURCE_LABELS = {"quickAnswer": "Computed", "languageModel": "Model", "fallback": "No answer"}


def create_app() -> FastAPI:
    device_token = os.environ.get("DEVICE_TOKEN", "")
    caregiver_password = os.environ.get("CAREGIVER_PASSWORD", "")
    if len(device_token) < 16 or len(caregiver_password) < 8:
        raise RuntimeError(
            "Set DEVICE_TOKEN (at least 16 characters) and CAREGIVER_PASSWORD (at least 8 characters)."
        )
    retention_days = int(os.environ.get("RETENTION_DAYS", "90"))
    database = Database(
        Path(os.environ.get("DATABASE_PATH", "data/assistent.sqlite3")),
        Path(os.environ.get("SEED_PROFILE", REPO_SEED)),
    )

    app = FastAPI(title="Assistent backend", docs_url=None, redoc_url=None, openapi_url=None)
    templates = Jinja2Templates(directory=HERE / "templates")
    basic = HTTPBasic()

    def same(a: str, b: str) -> bool:
        return hmac.compare_digest(a.encode(), b.encode())

    def require_device(authorization: str = Header(default="")) -> None:
        scheme, _, token = authorization.partition(" ")
        if scheme.lower() != "bearer" or not same(token, device_token):
            raise HTTPException(status_code=401, detail="Invalid device token")

    def require_caregiver(request: Request, credentials: HTTPBasicCredentials = Depends(basic)) -> None:
        if not same(credentials.password, caregiver_password):
            raise HTTPException(status_code=401, detail="Wrong password",
                                headers={"WWW-Authenticate": "Basic"})
        # Browsers resend Basic credentials automatically, so refuse form posts
        # that come from another site.
        if request.method != "GET":
            origin = request.headers.get("origin")
            if origin and urlparse(origin).netloc != request.headers.get("host"):
                raise HTTPException(status_code=403, detail="Cross-site request refused")

    # ---- Device API -------------------------------------------------------

    @app.get("/api/device/profile", dependencies=[Depends(require_device)])
    def device_profile(response: Response, if_none_match: str = Header(default="")):
        version, profile, _ = database.get_profile()
        etag = f'"{version}"'
        database.touch_device(profile_version=version)
        if if_none_match == etag:
            return Response(status_code=304, headers={"ETag": etag})
        response.headers["ETag"] = etag
        return {"version": version, "profile": profile.model_dump()}

    @app.post("/api/device/log", dependencies=[Depends(require_device)])
    def device_log(batch: LogBatch):
        added = database.add_entries(batch.entries)
        database.purge_older_than(retention_days)
        database.touch_device()
        return {"received": len(batch.entries), "new": added}

    @app.get("/healthz")
    def health():
        return {"ok": True}

    # ---- Caregiver dashboard ----------------------------------------------

    @app.get("/", response_class=HTMLResponse, dependencies=[Depends(require_caregiver)])
    def timeline(request: Request, days: int = 7):
        days = max(1, min(days, retention_days))
        version, profile, _ = database.get_profile()
        zone = ZoneInfo(profile.timeZone)
        by_day: OrderedDict[str, list[dict]] = OrderedDict()
        unanswered = 0
        for row in database.entries_since(days):
            local = datetime.fromisoformat(row["date"]).astimezone(zone)
            missed = row["source"] == "fallback" and row["heard"] != ""
            unanswered += missed
            by_day.setdefault(local.strftime("%A %-d %B %Y"), []).append({
                "time": local.strftime("%H:%M"), "heard": row["heard"], "said": row["said"],
                "source": SOURCE_LABELS[row["source"]] if row["heard"] else "Nothing heard", "missed": missed,
            })
        device = database.device_status()
        last_seen = None
        if device:
            last_seen = datetime.fromisoformat(device["last_seen"]).astimezone(zone).strftime("%-d %B %H:%M")
        return templates.TemplateResponse(request, "timeline.html", {
            "by_day": by_day, "days": days, "unanswered": unanswered,
            "total": sum(len(v) for v in by_day.values()),
            "last_seen": last_seen, "version": version,
            "device_version": device["profile_version"] if device else None,
            "retention_days": retention_days,
        })

    def profile_page(request: Request, profile: dict, saved: bool = False, errors: list[str] | None = None,
                     status_code: int = 200):
        return templates.TemplateResponse(request, "profile.html", {
            "p": profile, "saved": saved, "errors": errors or [], "weekdays": WEEKDAYS,
        }, status_code=status_code)

    @app.get("/profile", response_class=HTMLResponse, dependencies=[Depends(require_caregiver)])
    def edit_profile(request: Request, saved: bool = False):
        _, profile, _ = database.get_profile()
        return profile_page(request, profile.model_dump(), saved=saved)

    @app.post("/profile", response_class=HTMLResponse, dependencies=[Depends(require_caregiver)])
    async def save_profile(request: Request):
        form = await request.form()
        _, current, _ = database.get_profile()
        text = lambda name: str(form.get(name, "")).strip()

        facts = [
            {"topic": topic.strip(), "text": body.strip()}
            for topic, body in zip(form.getlist("fact_topic"), form.getlist("fact_text"))
            if topic.strip() or body.strip()
        ]
        schedule = []
        times, texts = form.getlist("schedule_time"), form.getlist("schedule_text")
        for index, (time, body) in enumerate(zip(times, texts)):
            if not (time.strip() or body.strip()):
                continue
            days = sorted(int(day) for day in form.getlist(f"schedule_days_{index}"))
            schedule.append({"time": time.strip(), "text": body.strip(),
                             "weekdays": days if 0 < len(days) < 7 else None})

        candidate = {
            "assistantName": text("assistantName"),
            "userName": text("userName"),
            "caregiverName": text("caregiverName"),
            "timeZone": current.timeZone,
            "abilities": {name: form.get(f"ability_{name}") == "on"
                          for name in ("orientation", "personalFacts", "conversation", "memoryHelp")},
            "persona": text("persona"),
            "facts": facts,
            "dailySchedule": schedule,
            "phrases": {name: text(f"phrase_{name}") for name in ("didNotHear", "doNotKnow", "nothingPlanned")},
            "speech": {"rate": text("speech_rate") or "0.85",
                       "voiceIdentifier": current.speech.voiceIdentifier},
        }
        try:
            profile = Profile.model_validate(candidate)
        except ValidationError as error:
            messages = [f"{' / '.join(str(part) for part in e['loc'])}: {e['msg']}" for e in error.errors()]
            return profile_page(request, candidate, errors=messages, status_code=422)
        database.save_profile(profile)
        return RedirectResponse("/profile?saved=true", status_code=303)

    @app.post("/log/delete", dependencies=[Depends(require_caregiver)])
    def delete_log():
        database.delete_all_entries()
        return RedirectResponse("/", status_code=303)

    return app
