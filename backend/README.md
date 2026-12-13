# Backend and dashboard

A small service for the caregiver. It stores the assistant's profile and the text of what
was asked and answered. It never receives audio and runs no models.

- **Timeline** (`/`): what she asked, what it answered, and what it could not answer.
- **Profile** (`/profile`): abilities, facts, daily plan, names, tone and fixed sentences.
- **Device API** (`/api/device/...`): the app fetches the profile and uploads its log.

## Run locally

    cd backend
    python -m venv .venv && . .venv/bin/activate
    pip install -e ".[dev]"
    DEVICE_TOKEN=$(openssl rand -hex 24) CAREGIVER_PASSWORD='choose one' \
      uvicorn --factory app.main:create_app --reload

Open http://127.0.0.1:8000 and sign in with any user name and the caregiver password.

## Settings

| Variable | Meaning |
|---|---|
| `DEVICE_TOKEN` | Secret the app sends. At least 16 characters. Required. |
| `CAREGIVER_PASSWORD` | Dashboard password. At least 8 characters. Required. |
| `DATABASE_PATH` | SQLite file. Default `data/assistent.sqlite3`. |
| `RETENTION_DAYS` | Conversations older than this are deleted. Default 90. |
| `SEED_PROFILE` | Profile used the first time. Default is the one bundled with the app. |

## Deploying

This holds health-related data about a vulnerable person. Run it only behind HTTPS, in the
EU, and keep the SQLite file on an encrypted disk. The password and token travel with
every request, so plain HTTP would expose them.

## Tests

    pytest
