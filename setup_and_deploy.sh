#!/usr/bin/env bash

# Exit immediately if a command exits with a non-zero status
set -e

echo "====================================================================="
echo "  Google Search Console MCP Server - Deployment Automation Script    "
echo "====================================================================="

# ---------------------------------------------------------
# 1. Capture Project Configurations
# ---------------------------------------------------------
read -p "Enter your GCP Project ID: " PROJECT_ID
if [ -z "$PROJECT_ID" ]; then
  echo "❌ Error: Project ID is required."
  exit 1
fi

read -p "Enter your Cloud Run Region [us-central1]: " REGION
REGION=${REGION:-us-central1}

read -p "Enter your Cloud Run Service Name [gsc-mcp-server]: " SERVICE_NAME
SERVICE_NAME=${SERVICE_NAME:-gsc-mcp-server}

echo ""
echo "Configuration Summary:"
echo "- Project ID:   $PROJECT_ID"
echo "- Region:       $REGION"
echo "- Service Name: $SERVICE_NAME"
echo ""

# Set active project
echo "Setting active gcloud project to $PROJECT_ID..."
gcloud config set project "$PROJECT_ID"

# ---------------------------------------------------------
# 2. Enable Required APIs
# ---------------------------------------------------------
echo "Enabling required APIs..."
gcloud services enable \
  secretmanager.googleapis.com \
  searchconsole.googleapis.com \
  run.googleapis.com \
  artifactregistry.googleapis.com \
  logging.googleapis.com

# ---------------------------------------------------------
# 3. Secret Creation Helpers
# ---------------------------------------------------------
prompt_and_save_secret() {
  local SECRET_NAME=$1
  local SECRET_DESC=$2
  local SECRET_VALUE=""
  
  while [ -z "$SECRET_VALUE" ]; do
    read -sp "Enter value for $SECRET_DESC ($SECRET_NAME): " SECRET_VALUE
    echo ""
  done
  
  if ! gcloud secrets describe "$SECRET_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud secrets create "$SECRET_NAME" --replication-policy="automatic" --project="$PROJECT_ID"
  fi
  
  echo -n "$SECRET_VALUE" | gcloud secrets versions add "$SECRET_NAME" --data-file=- --project="$PROJECT_ID"
  echo "✔ Saved secret '$SECRET_NAME' to Secret Manager."
}

check_and_create_secret() {
  local SECRET_NAME=$1
  local SECRET_DESC=$2
  
  if gcloud secrets describe "$SECRET_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then
    echo "✔ Secret '$SECRET_NAME' already exists in Secret Manager."
    read -p "Do you want to update it with a new version? (y/N): " UPDATE_SECRET
    if [[ "$UPDATE_SECRET" =~ ^[Yy]$ ]]; then
      prompt_and_save_secret "$SECRET_NAME" "$SECRET_DESC"
    fi
  else
    echo "➕ Secret '$SECRET_NAME' does not exist."
    prompt_and_save_secret "$SECRET_NAME" "$SECRET_DESC"
  fi
}

prompt_and_save_sa_secret() {
  local SECRET_NAME="GCP_SERVICE_ACCOUNT_KEY_JSON"
  local FILE_PATH=""
  
  while [ -z "$FILE_PATH" ] || [ ! -f "$FILE_PATH" ]; do
    read -p "Enter local path to Service Account JSON key file: " FILE_PATH
    if [ ! -f "$FILE_PATH" ]; then
      echo "❌ File not found at '$FILE_PATH'. Please check the path."
    fi
  done
  
  local SECRET_VALUE=$(cat "$FILE_PATH")
  
  if ! gcloud secrets describe "$SECRET_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud secrets create "$SECRET_NAME" --replication-policy="automatic" --project="$PROJECT_ID"
  fi
  
  echo -n "$SECRET_VALUE" | gcloud secrets versions add "$SECRET_NAME" --data-file=- --project="$PROJECT_ID"
  echo "✔ Saved Service Account key to secret '$SECRET_NAME' in Secret Manager."
}

# ---------------------------------------------------------
# 4. Interactive Credentials Setup
# ---------------------------------------------------------
echo "---------------------------------------------------------"
echo "Select Google API Authentication Mode:"
echo "1) OAuth2 Credentials (Client ID, Client Secret, Refresh Token) [RECOMMENDED]"
echo "2) GCP Service Account JSON Key"
echo "3) Re-use existing configured credentials in Secret Manager"
echo "---------------------------------------------------------"
read -p "Choose option (1/2/3) [1]: " AUTH_MODE
AUTH_MODE=${AUTH_MODE:-1}

SECRETS_LIST=()

case "$AUTH_MODE" in
  1)
    echo "Configuring OAuth2 Credentials..."
    check_and_create_secret "GSC_CLIENT_ID" "GSC OAuth2 Client ID"
    check_and_create_secret "GSC_CLIENT_SECRET" "GSC OAuth2 Client Secret"
    check_and_create_secret "GSC_REFRESH_TOKEN" "GSC OAuth2 Refresh Token"
    SECRETS_LIST+=("GSC_CLIENT_ID" "GSC_CLIENT_SECRET" "GSC_REFRESH_TOKEN")
    ;;
  2)
    echo "Configuring Service Account..."
    if gcloud secrets describe "GCP_SERVICE_ACCOUNT_KEY_JSON" --project="$PROJECT_ID" >/dev/null 2>&1; then
      echo "✔ Secret 'GCP_SERVICE_ACCOUNT_KEY_JSON' already exists."
      read -p "Do you want to update it with a new key file? (y/N): " UPDATE_SA
      if [[ "$UPDATE_SA" =~ ^[Yy]$ ]]; then
        prompt_and_save_sa_secret
      fi
    else
      prompt_and_save_sa_secret
    fi
    SECRETS_LIST+=("GCP_SERVICE_ACCOUNT_KEY_JSON")
    ;;
  *)
    echo "Re-using existing credentials..."
    # We will attempt to bind all standard secrets if they exist
    for sec in GSC_CLIENT_ID GSC_CLIENT_SECRET GSC_REFRESH_TOKEN GCP_SERVICE_ACCOUNT_KEY_JSON; do
      if gcloud secrets describe "$sec" --project="$PROJECT_ID" >/dev/null 2>&1; then
        SECRETS_LIST+=("$sec")
      fi
    done
    ;;
esac

# ---------------------------------------------------------
# 5. Security: MCP API Key Configuration
# ---------------------------------------------------------
echo ""
echo "---------------------------------------------------------"
echo "Security Configuration (API Key for MCP /sse endpoint):"
echo "1) Generate a secure random API Key and save to Secret Manager [RECOMMENDED]"
echo "2) Manually input an API Key"
echo "3) Open Access (No API Key authentication - NOT RECOMMENDED for production)"
echo "---------------------------------------------------------"
read -p "Choose option (1/2/3) [1]: " SEC_MODE
SEC_MODE=${SEC_MODE:-1}

API_KEY_VAL=""
case "$SEC_MODE" in
  1)
    # Generate 32-character random key
    API_KEY_VAL=$(openssl rand -hex 16 2>/dev/null || env LC_ALL=C tr -dc 'a-zA-Z0-9' < /dev/urandom | head -c 32)
    echo "Generated API Key: $API_KEY_VAL"
    
    if ! gcloud secrets describe "MCP_API_KEY" --project="$PROJECT_ID" >/dev/null 2>&1; then
      gcloud secrets create "MCP_API_KEY" --replication-policy="automatic" --project="$PROJECT_ID"
    fi
    echo -n "$API_KEY_VAL" | gcloud secrets versions add "MCP_API_KEY" --data-file=- --project="$PROJECT_ID"
    echo "✔ Saved generated key to secret 'MCP_API_KEY' in Secret Manager."
    SECRETS_LIST+=("MCP_API_KEY")
    ;;
  2)
    check_and_create_secret "MCP_API_KEY" "MCP Server Endpoint API Key"
    SECRETS_LIST+=("MCP_API_KEY")
    ;;
  *)
    echo "⚠️ Warning: Server endpoint will be open to the public."
    ;;
esac

# ---------------------------------------------------------
# 6. IAM Configuration
# ---------------------------------------------------------
echo ""
echo "Retrieving project number..."
PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)")
SERVICE_ACCOUNT="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"
echo "Cloud Run Default Service Account: $SERVICE_ACCOUNT"

echo "Granting Secret Accessor permissions on configured secrets..."
for SECRET in "${SECRETS_LIST[@]}"; do
  echo "Binding roles/secretmanager.secretAccessor on '$SECRET' for $SERVICE_ACCOUNT..."
  gcloud secrets add-iam-policy-binding "$SECRET" \
    --member="serviceAccount:${SERVICE_ACCOUNT}" \
    --role="roles/secretmanager.secretAccessor" \
    --project="$PROJECT_ID" >/dev/null
done

# ---------------------------------------------------------
# 7. Build Deploy Secret Binding String
# ---------------------------------------------------------
SECRETS_BINDING=""
for SECRET in "${SECRETS_LIST[@]}"; do
  if [ -n "$SECRETS_BINDING" ]; then
    SECRETS_BINDING="${SECRETS_BINDING},"
  fi
  SECRETS_BINDING="${SECRETS_BINDING}${SECRET}=${SECRET}:latest"
done

# ---------------------------------------------------------
# 8. Deploy to Cloud Run
# ---------------------------------------------------------
echo ""
echo "Deploying service '$SERVICE_NAME' to Cloud Run in region '$REGION'..."
echo "Command:"
echo "gcloud run deploy \"$SERVICE_NAME\" \\"
echo "  --source . \\"
echo "  --region \"$REGION\" \\"
echo "  --project \"$PROJECT_ID\" \\"
if [ -n "$SECRETS_BINDING" ]; then
  echo "  --set-secrets=\"$SECRETS_BINDING\" \\"
fi
echo "  --allow-unauthenticated"
echo ""

# Deploy execution
gcloud run deploy "$SERVICE_NAME" \
  --source . \
  --region "$REGION" \
  --project "$PROJECT_ID" \
  --set-secrets="$SECRETS_BINDING" \
  --allow-unauthenticated

# ---------------------------------------------------------
# 9. Output Integration Details
# ---------------------------------------------------------
SERVICE_URL=$(gcloud run services describe "$SERVICE_NAME" --region "$REGION" --project "$PROJECT_ID" --format="value(status.url)")

echo ""
echo "====================================================================="
echo "🎉 Deployment Completed Successfully!"
echo "====================================================================="
echo "Cloud Run Service URL: $SERVICE_URL"
echo ""
echo "To connect your MCP client (like Claude Desktop or Antigravity):"
echo "Add the following config to your mcp_config.json:"
echo ""

if [[ " ${SECRETS_LIST[*]} " =~ " MCP_API_KEY " ]]; then
  # Grab the key version
  RETRIEVED_KEY=$(gcloud secrets versions payload latest --secret="MCP_API_KEY" --project="$PROJECT_ID" 2>/dev/null || echo "[YOUR_MCP_API_KEY]")
  echo "{"
  echo "  \"mcpServers\": {"
  echo "    \"gsc-cloud-run\": {"
  echo "      \"url\": \"$SERVICE_URL/sse?apiKey=$RETRIEVED_KEY\""
  echo "    }"
  echo "  }"
  echo "}"
else
  echo "{"
  echo "  \"mcpServers\": {"
  echo "    \"gsc-cloud-run\": {"
  echo "      \"url\": \"$SERVICE_URL/sse\""
  echo "    }"
  echo "  }"
  echo "}"
fi
echo "====================================================================="
echo ""
