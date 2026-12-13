# Build from the repository root so the seed profile is available:
#   docker build -f backend/Dockerfile -t assistent-backend .
FROM python:3.13-slim
WORKDIR /srv
COPY backend/pyproject.toml ./
COPY backend/app ./app
RUN pip install --no-cache-dir .
COPY App/Resources/profile.da.json /srv/seed/profile.da.json
ENV SEED_PROFILE=/srv/seed/profile.da.json DATABASE_PATH=/data/assistent.sqlite3
VOLUME /data
EXPOSE 8000
CMD ["uvicorn", "--factory", "app.main:create_app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
