# HNG Task 1 — Automated Deploy Script

Small Bash-based deployment toolkit to clone a Git repository, prepare a remote Ubuntu server (Docker + Nginx), deploy an application (Dockerfile or docker-compose), configure Nginx as a reverse proxy, and validate the deployment.

## Content
- deploy.sh — main deployment script (interactive)
-
## Prerequisites (local)
- Bash (recommended: /bin/bash)
- git, rsync, ssh client
- A GitHub Personal Access Token (PAT) if cloning private repos
- Executable permission on scripts: chmod +x deploy.sh

## Remote server requirements
- Ubuntu (script installs Docker & NGINX)
- SSH access with a private key and a user that can use sudo
- Port 80 must be available for Nginx reverse proxy
- If app exposes a specific port, provide it when prompted

## Quick start
1. Make the script executable:
   chmod +x deploy.sh

2. Run the deploy script and follow prompts:
   ./deploy.sh

3. To cleanup remote deployment (remove app and nginx config):
   ./deploy.sh --cleanup

Logs are written to deploy_YYYYMMDD.log in the working directory.

## How it works (high level)
1. Prompt user for:
   - Repository URL
   - GitHub PAT
   - Branch (defaults to main)
   - Remote SSH user, IP, SSH key path
   - Application container port

2. Clone or pull the repository (uses authenticated URL with PAT)

3. Check for Dockerfile or compose.yaml in the repo

4. Prepare remote server:
   - Installs Docker, Docker Compose plugin and Nginx
   - Adds remote user to docker group

5. Transfer application files via rsync and start containers:
   - Uses docker compose if compose.yaml is present
   - Builds and runs container otherwise

6. Configure Nginx on the remote host (reverse proxy to localhost:<APP_PORT>)

7. Validate deployment by running docker ps and curling the service locally on the remote host

## Common issues & fixes
- "Illegal option -o pipefail" — ensure shebang is `#!/bin/bash`
- "unbound variable" with `set -u` — scripts use safe expansions like `${1:-}` for positional args
- Directory already exists when cloning — repo name is derived with `basename` and script checks that directory; remove or pull instead of re-cloning
- Dockerfile not found — confirm file is named `Dockerfile` or `compose.yaml` and located at repo root
- SSH failures — verify SSH key path, permissions, and that remote IP/user are reachable
- Heredoc / quoting issues for remote SSH file writes — script uses quoted heredocs to avoid local variable expansion

## Extending / customizing
- Add HEALTHCHECK to your Dockerfile and use a wait_for_docker_health helper to validate container health
- Change Nginx template in `configuring_nginx()` to set server_name, SSL, or other headers
- For CI, convert interactive prompts to environment variables and skip user prompts