import base64
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.models import Profile

SEED = Path(__file__).parents[2] / "App" / "Resources" / "profile.da.json"
DEVICE = {"Authorization": "Bearer device-token-0123456789"}
CAREGIVER = {"Authorization": "Basic " + base64.b64encode(b"david:correct horse").decode()}


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("DEVICE_TOKEN", "device-token-0123456789")
    monkeypatch.setenv("CAREGIVER_PASSWORD", "correct horse")
    monkeypatch.setenv("DATABASE_PATH", str(tmp_path / "db.sqlite3"))
    monkeypatch.setenv("RETENTION_DAYS", "30")
    from app.main import create_app
    return TestClient(create_app(), follow_redirects=False)


def entry(heard="Hvad hedder min søn?", said="Din søn hedder David.", source="languageModel", age=timedelta()):
    date = (datetime.now(timezone.utc) - age).replace(microsecond=0)
    return {"date": date.isoformat().replace("+00:00", "Z"), "heard": heard, "said": said, "source": source}


def profile_form(**overrides):
    form = {
        "assistantName": "Ida", "userName": "Mor", "caregiverName": "David",
        "ability_orientation": "on", "ability_conversation": "on",
        "persona": "Rolig.", "speech_rate": "0.8",
        "fact_topic": ["Familie", "", ""], "fact_text": ["Din søn hedder David.", "", ""],
        "schedule_time": ["12:00", "10:00", ""], "schedule_text": ["Frokost", "Gymnastik", ""],
        "schedule_days_1": ["2", "4"],
        "phrase_didNotHear": "Jeg hørte dig ikke.", "phrase_doNotKnow": "Det ved jeg ikke.",
        "phrase_nothingPlanned": "Intet planlagt.",
    }
    form.update(overrides)
    return form


def test_bundled_app_profile_matches_schema():
    Profile.model_validate_json(SEED.read_text(encoding="utf-8"))


def test_refuses_to_start_without_secrets(monkeypatch, tmp_path):
    monkeypatch.setenv("DEVICE_TOKEN", "short")
    monkeypatch.setenv("CAREGIVER_PASSWORD", "correct horse")
    from app.main import create_app
    with pytest.raises(RuntimeError):
        create_app()


def test_auth_is_required_and_separate(client):
    assert client.get("/api/device/profile").status_code == 401
    assert client.get("/api/device/profile", headers={"Authorization": "Bearer wrong"}).status_code == 401
    assert client.get("/api/device/profile", headers=CAREGIVER).status_code == 401
    assert client.get("/").status_code == 401
    assert client.get("/", headers=DEVICE).status_code == 401
    assert client.post("/api/device/log", json={"entries": []}).status_code == 401
    assert client.get("/healthz").status_code == 200


def test_device_fetches_seeded_profile_with_etag(client):
    response = client.get("/api/device/profile", headers=DEVICE)
    assert response.status_code == 200
    assert response.json()["version"] == 1
    assert response.json()["profile"] == json.loads(Profile.model_validate_json(SEED.read_text()).model_dump_json())
    again = client.get("/api/device/profile", headers={**DEVICE, "If-None-Match": response.headers["ETag"]})
    assert again.status_code == 304


def test_log_upload_is_idempotent_and_shown(client):
    batch = {"entries": [entry(), entry("Hvor er mine nøgler?", "Det ved jeg ikke.", "fallback"),
                         entry("", "Jeg hørte dig ikke.", "fallback", age=timedelta(minutes=1))]}
    assert client.post("/api/device/log", json=batch, headers=DEVICE).json() == {"received": 3, "new": 3}
    assert client.post("/api/device/log", json=batch, headers=DEVICE).json() == {"received": 3, "new": 0}

    page = client.get("/", headers=CAREGIVER)
    assert page.status_code == 200
    assert "Hvad hedder min søn?" in page.text
    assert "Hvor er mine nøgler?" in page.text
    assert "<b>3</b>exchanges" in page.text
    assert "<b>1</b>questions it could not answer" in page.text


def test_old_entries_are_purged_and_bad_entries_rejected(client):
    old = {"entries": [entry("gammel", age=timedelta(days=40)), entry("ny")]}
    assert client.post("/api/device/log", json=old, headers=DEVICE).status_code == 200
    page = client.get("/?days=30", headers=CAREGIVER).text
    assert "ny" in page and "gammel" not in page
    bad = {"entries": [{**entry(), "source": "cloud"}]}
    assert client.post("/api/device/log", json=bad, headers=DEVICE).status_code == 422


def test_transcript_text_is_escaped(client):
    client.post("/api/device/log", json={"entries": [entry("<script>alert(1)</script>")]}, headers=DEVICE)
    page = client.get("/", headers=CAREGIVER).text
    assert "<script>alert(1)</script>" not in page
    assert "&lt;script&gt;" in page


def test_caregiver_edits_profile_and_device_receives_it(client):
    assert "Din søn hedder David." in client.get("/profile", headers=CAREGIVER).text
    saved = client.post("/profile", data=profile_form(), headers=CAREGIVER)
    assert saved.status_code == 303

    body = client.get("/api/device/profile", headers={**DEVICE, "If-None-Match": '"1"'})
    assert body.status_code == 200
    profile = body.json()["profile"]
    assert body.json()["version"] == 2
    assert profile["abilities"] == {"orientation": True, "personalFacts": False,
                                    "conversation": True, "memoryHelp": False}
    assert profile["facts"] == [{"topic": "Familie", "text": "Din søn hedder David."}]
    assert profile["dailySchedule"] == [
        {"time": "12:00", "text": "Frokost", "weekdays": None},
        {"time": "10:00", "text": "Gymnastik", "weekdays": [2, 4]},
    ]
    assert profile["speech"]["rate"] == 0.8
    assert profile["timeZone"] == "Europe/Copenhagen"


def test_invalid_profile_is_not_saved(client):
    response = client.post("/profile", data=profile_form(phrase_doNotKnow="", speech_rate="9"), headers=CAREGIVER)
    assert response.status_code == 422
    assert "Not saved" in response.text
    assert client.get("/api/device/profile", headers=DEVICE).json()["version"] == 1


def test_cross_site_post_is_refused(client):
    headers = {**CAREGIVER, "Origin": "https://evil.example"}
    assert client.post("/profile", data=profile_form(), headers=headers).status_code == 403
    assert client.post("/log/delete", headers=headers).status_code == 403


def test_delete_all_conversations(client):
    client.post("/api/device/log", json={"entries": [entry()]}, headers=DEVICE)
    assert client.post("/log/delete", headers=CAREGIVER).status_code == 303
    assert "Nothing has been synced" in client.get("/", headers=CAREGIVER).text
