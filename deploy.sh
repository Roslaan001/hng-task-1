#!/bin/bash

# Simple logging function to append to a log file
log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') - $1"
>> "$LOG_FILE"
}

log_section() {
  echo "=============================="
  log "🔹 $1"
  echo "=============================="
}


set -e  # exit immediately if a command fails
set -o pipefail  # catch errors in pipelines
set -u # treat unset variables as an error


trap 'log "ERROR on line $LINENO (exit code $?)." && exit 1' ERR



collecting_user_input() {
  log_section "Prompting user for input"
  printf "Enter Git repository URL: "
  read REPO_URL
  if [ -z "$REPO_URL" ]; then
    printf "Repo URL is required.\n"
    exit 1
  fi

  printf "Enter your GitHub Personal Access Token (PAT): "
  read PAT
  if [ -z "$PAT" ]; then
    printf "PAT is required.\n"
    exit 1
  fi

  printf "Enter your branch name [default: main]: "
  read BRANCH
  BRANCH=${BRANCH:-main}

  printf "Enter remote server username: "
  read REMOTE_USER

  printf "Enter remote server IP address: "
  read REMOTE_IP \n

  printf "Enter the path to your SSH private key: "
  read SSH_KEY
  if [ ! -f "$SSH_KEY" ]; then
    printf "SSH key not found.\n"
    exit 1
  fi

  printf "Enter application container port: "
  read APP_PORT
  if [ -z "$APP_PORT" ]; then
    printf "Application port is required.\n"
    exit 1
  fi

  log "User input collected without any error."
}

cloning_the_repo() {
  log_section "Cloning the repository............"
  REPO_NAME=$(basename "$REPO_URL" .git)
  AUTH_URL=$(echo "$REPO_URL" | sed "s#https://#https://$PAT@#")

  if [ -d "$REPO_NAME" ]; then
    log "Repo exists. Pulling the latest changes..."
    cd "$REPO_NAME" || exit 1
    git pull origin "$BRANCH"
    cd ..
  else
    log "Cloning the repository..."
    git clone -b "$BRANCH" "$AUTH_URL"
  fi
}



check_for_dockerfile() {
  log_section "Checking whether Dockerfile or docker-compose.yaml file exists"
  REPO_NAME=$(basename "$REPO_URL" .git)
  cd "$REPO_NAME" || exit 1

  if [ -f "Dockerfile" ] || [ -f "compose.yaml" ]; then
    log "Dockerfile or docker-compose.yaml found."
  else
    printf "No Dockerfile or docker-compose.yml found. Exiting.\n"
    exit 1
  fi

  log "Project files verified successfully."

}


check_ssh_connection() {
  log_section "Checking SSH connection to $REMOTE_IP"
  ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 "$REMOTE_USER@$REMOTE_IP" "echo SSH OK" > /dev/null 2>&1
  if [ $? -ne 0 ]; then
    printf "SSH connection failed.\n"
    exit 1
  fi
  log "SSH connectivity is working fine and well."
}

preparing_the_remote_server() {
    log_section "Preparing the remote server"
  ssh -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_IP" <<EOF
    set -e
    # Add Docker's official GPG key:
    sudo apt-get update
    sudo apt-get install ca-certificates curl
    sudo install -m 0755 -d /etc/apt/keyrings
    sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    sudo chmod a+r /etc/apt/keyrings/docker.asc

    # Add the repository to Apt sources:
    echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
    $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | \
    sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
    sudo apt-get update
    sudo apt-get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin -y
    sudo apt install nginx -y
    sudo usermod -aG docker "$REMOTE_USER"
    sudo systemctl enable docker nginx
    sudo systemctl start docker nginx
EOF
  log "Remote server prepared."
}

deploying_the_application() {
    log_section "Deploying the application, copying files to remote server first"
  rsync -az -e "ssh -i $SSH_KEY -o StrictHostKeyChecking=no" "$REPO_NAME/" "$REMOTE_USER@$REMOTE_IP:~/app/" || {
  log "Rsync failed."
  exit 1
}

  
  ssh -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_IP" <<EOF
    cd ~/app/
    if [ -f compose.yaml ]; then
      docker compose down || true
      docker compose up -d --build
    else
      docker build -t myapp .
      docker run -d -p $APP_PORT:$APP_PORT myapp
    fi
EOF
  log "Application deployed successfully without error."
}

configuring_nginx() {
    log_section "Configuring Nginx reverse proxy"
  log "Configuring Nginx reverse proxy..."

  ssh -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_IP" <<'EOF'
    sudo mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled

    # Write a proper Nginx config (note: using single quotes on EOF prevents local expansion)
    cat <<'NGINX' | sudo tee /etc/nginx/sites-available/app > /dev/null
server {
    listen 80;
    server_name _;
    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX

    sudo ln -sf /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app
    sudo nginx -t && sudo systemctl reload nginx
EOF

  log "Nginx configured successfully."
}



validate_deployment() {
    log_section "Validating deployment"
  ssh -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_IP" <<EOF
    docker ps
    curl -I http://localhost:$APP_PORT || echo "Application not responding on port $APP_PORT"
EOF
  log "Deployment validated and server running well."
}

cleanup() {
    log_section "Cleaning up remote server and other resources"
  ssh -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_IP" <<EOF
    docker-compose down || true
    sudo rm -rf ~/app
    sudo rm /etc/nginx/sites-enabled/app
    sudo rm /etc/nginx/sites-available/app
    sudo systemctl reload nginx
EOF
  log "Cleanup done."
}

LOG_FILE="deploy_$(date '+%Y%m%d').log"
exec > >(tee -a "$LOG_FILE") 2>&1


if [ "${1:-}" = "--cleanup" ]; then
    cleanup
    exit 0
fi

collecting_user_input
cloning_the_repo
check_for_dockerfile
check_ssh_connection
preparing_the_remote_server
deploying_the_application
configuring_nginx
validate_deployment

printf "Deployment complete! Logs written to %s\n" "$LOG_FILE"
