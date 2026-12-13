# Deploying to a small EU server

The result is the dashboard at `https://your-domain`, with HTTPS handled automatically.
The smallest server any provider sells is enough: 1 CPU, 1 to 2 GB memory.

## What you need

1. A small Linux server (Ubuntu 24.04) in an EU data centre. Any EU provider works, for
   example Hetzner (Germany, Finland) or Scaleway (France). Choosing an EU company in an
   EU location keeps the data under EU law only.
2. A domain or subdomain you control, for example `assistent.yourdomain.dk`, with an
   A record pointing at the server's IP address.

## Steps on the server

    # 1. Docker
    curl -fsSL https://get.docker.com | sh

    # 2. Firewall: only SSH and web
    ufw allow OpenSSH && ufw allow 80/tcp && ufw allow 443/tcp && ufw --force enable

    # 3. The code
    git clone https://github.com/DaBs/alzheimers-assistant
    cd alzheimers-assistant/deploy

    # 4. Settings
    cp .env.example .env
    nano .env          # set DOMAIN, DEVICE_TOKEN, CAREGIVER_PASSWORD
    chmod 600 .env

    # 5. Start
    docker compose up -d --build

Open `https://your-domain`. Sign in with any user name and your `CAREGIVER_PASSWORD`.
The first visit can take half a minute while the certificate is issued.

## Connecting the app

Put a file `Assistent/sync.json` in the app's Application Support folder:

    {"serverURL": "https://your-domain", "deviceToken": "the DEVICE_TOKEN from .env"}

## Looking after it

- **Update:** `git pull && docker compose up -d --build`
- **Logs:** `docker compose logs -f backend`
- **Backup:** `./backup.sh` writes a copy of the database to `backups/`. Run it nightly
  with cron (`0 3 * * * cd /root/alzheimers-assistant/deploy && ./backup.sh`) and keep the
  copies somewhere encrypted, since they contain her conversations.
- **Security updates:** `apt install unattended-upgrades` keeps the server patched.

## Privacy notes

- Only text is stored: what was heard, what was answered, and the profile. Never audio.
- Conversations older than `RETENTION_DAYS` are deleted automatically, and the dashboard
  has a button that deletes all of them at once.
- The dashboard asks search engines not to index it, and everything requires the password
  or the device token.
- Choose a provider that offers a data processing agreement, and turn on disk encryption
  if the provider offers it.
