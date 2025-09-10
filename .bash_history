
# --- Recreate a clean validator (short, focused) ---
cat > gke_hackathon_validate.sh <<'SCRIPT'
#!/usr/bin/env bash
set -u
PASS=0; FAIL=0
headline(){ echo -e "\n\033[1;36m== $* ==\033[0m"; }
ok(){ echo -e "  \033[1;32mPASS\033[0m $*"; PASS=$((PASS+1)); }
bad(){ echo -e "  \033[1;31mFAIL\033[0m $*"; FAIL=$((FAIL+1)); }
note(){ echo -e "  \033[0;33mNOTE\033[0m $*"; }
sep(){ echo "---------------------------------------------"; }

PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value core/project 2>/dev/null)}"
REGION="${REGION:-asia-south1}"
CLUSTER_NAME="${CLUSTER_NAME:-online-boutique}"
NAMESPACE="${NAMESPACE:-default}"
export USE_GKE_GCLOUD_AUTH_PLUGIN=True

headline "Environment & Access"
[[ -z "$PROJECT_ID" || "$PROJECT_ID" == "(unset)" ]] && bad "No PROJECT_ID set" || ok "Project: $PROJECT_ID"
ACCT=$(gcloud auth list --filter=status:ACTIVE --format="value(account)" 2>/dev/null || true)
[[ -n "$ACCT" ]] && ok "Active account: $ACCT" || bad "No active gcloud account"

headline "Get cluster credentials"
gcloud container clusters get-credentials "$CLUSTER_NAME" --region "$REGION" >/dev/null 2>&1 && ok "Connected to cluster: $CLUSTER_NAME ($REGION)" || bad "Cannot connect to cluster"

headline "Kubernetes health"
(kubectl version --client --output=yaml >/dev/null 2>&1 || kubectl version --output=yaml >/dev/null 2>&1) && ok "kubectl reachable" || bad "kubectl not working"
kubectl get ns >/dev/null 2>&1 && ok "API lists namespaces" || bad "Cannot list namespaces"
kubectl get nodes >/dev/null 2>&1 && ok "Nodes visible" || bad "Cannot list nodes"

headline "Online Boutique base app"
STORE_IP=$(kubectl -n "$NAMESPACE" get svc frontend-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
[[ -n "$STORE_IP" ]] && ok "frontend-external LB IP: $STORE_IP" || bad "No external IP for frontend-external"
kubectl -n "$NAMESPACE" get deploy frontend productcatalogservice >/dev/null 2>&1 && ok "Deployments present: frontend, productcatalogservice" || bad "Missing frontend/productcatalogservice"
if [[ -n "$STORE_IP" ]]; then
  CODE=$(curl -sS -o /tmp/store.html -w "%{http_code}" "http://$STORE_IP/")
  [[ "$CODE" =~ ^(200|301|302)$ ]] && ok "Store homepage reachable (HTTP $CODE)" || { bad "Store homepage not reachable (HTTP $CODE)"; note "Check frontend logs";}
fi

headline "AI microservice (ai-svc)"
AI_IP=$(kubectl -n "$NAMESPACE" get svc ai-svc-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
[[ -n "$AI_IP" ]] && ok "ai-svc-external LB IP: $AI_IP" || bad "No external IP for ai-svc-external"
if kubectl -n "$NAMESPACE" get deploy ai-svc >/dev/null 2>&1; then
  READY=$(kubectl -n "$NAMESPACE" get deploy ai-svc -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo 0)
  [[ "${READY:-0}" -ge 1 ]] && ok "ai-svc deployment ready ($READY/1)" || bad "ai-svc not ready"
else
  bad "ai-svc deployment not found"
fi
if [[ -n "$AI_IP" ]]; then
  CODE=$(curl -sS -m 10 -o /tmp/ai_health.json -w "%{http_code}" "http://$AI_IP/healthz" || true)
  if [[ "$CODE" == "200" ]] && jq -e '.ok==true' </tmp/ai_health.json >/dev/null 2>&1; then
    ok "ai-svc health OK"
  else
    bad "ai-svc /healthz failed (HTTP ${CODE:-000})"
    note "Logs: kubectl -n $NAMESPACE logs -l app=ai-svc --tail=200"
  fi
fi

headline "ADK agent"
ADK_IP=$(kubectl -n "$NAMESPACE" get svc adk-catalog-agent-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
[[ -n "$ADK_IP" ]] && ok "adk-catalog-agent-external LB IP: $ADK_IP" || bad "No external IP for adk-catalog-agent-external"
if kubectl -n "$NAMESPACE" get deploy adk-catalog-agent >/dev/null 2>&1; then
  READY=$(kubectl -n "$NAMESPACE" get deploy adk-catalog-agent -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo 0)
  [[ "${READY:-0}" -ge 1 ]] && ok "ADK deployment ready ($READY/1)" || bad "ADK deployment not ready"
else
  bad "ADK deployment not found"
fi
if [[ -n "$ADK_IP" ]]; then
  curl -sS "http://$ADK_IP/list-apps" -o /tmp/adk_apps.json || true
  if jq -e 'type=="array" and length>=1' </tmp/adk_apps.json >/dev/null 2>&1; then
    APP=$(jq -r '.[0]' </tmp/adk_apps.json)
    ok "ADK list-apps OK; using app: $APP"
  else
    APP=""; bad "ADK /list-apps returned unexpected result"
  fi
  if [[ -n "$APP" ]]; then
    SID="s$(date +%s)$RANDOM"
    curl -sS -X POST "http://$ADK_IP/apps/$APP/users/u1/sessions/$SID" \
      -H "Content-Type: application/json" -d '{"state":{"demo":true}}' -o /tmp/adk_session.json || true
    if jq -e '.id? // .session?.id?' </tmp/adk_session.json >/dev/null 2>&1; then
      ok "ADK session created"
    else
      curl -sS -X POST "http://$ADK_IP/apps/$APP/users/u1/sessions" \
        -H "Content-Type: application/json" \
        -d '{"session_id":"'"$SID"'","state":{"demo":true}}' \
        -o /tmp/adk_session.json || true
      jq -e '.id? // .session?.id?' </tmp/adk_session.json >/dev/null 2>&1 && ok "ADK session created" || { bad "ADK session create failed"; note "See /tmp/adk_session.json & ADK logs"; }
    fi
    curl -sN -X POST "http://$ADK_IP/run_sse" \
      -H "Content-Type: application/json" \
      -d '{"app_name":"'"$APP"'","user_id":"u1","session_id":"'"$SID"'","new_message":{"role":"user","parts":[{"text":"gift for a photographer under $200"}]},"streaming":false}' \
    | awk -v RS='' '/^[[:space:]]*data:/{out=$0; gsub(/^data: /,"",out); gsub(/\ndata: /,"\n",out); print out}' \
    | tail -n1 > /tmp/adk_last.json
    jq -e 'type=="object"' </tmp/adk_last.json >/dev/null 2>&1 && ok "ADK returned final JSON event" || { bad "ADK SSE parse produced no final JSON"; note "Check ADK logs"; }
  fi
fi

headline "In-cluster connectivity checks"
kubectl -n "$NAMESPACE" run netcheck --image=busybox:1.36 --restart=Never -it --rm \
  -- sh -c 'wget -qO- http://ai-svc:8080/healthz && echo' >/tmp/incluster_health.txt 2>/dev/null || true
grep -q '"ok":true' /tmp/incluster_health.txt && ok "In-cluster: ai-svc reachable (health OK)" || bad "In-cluster: cannot reach ai-svc"

headline "Summary"
echo "PASS: $PASS, FAIL: $FAIL"; sep
echo "URLs:"; echo "  Store (Online Boutique):  http://${STORE_IP:-<none>}"
echo "  AI service (Swagger):     http://${AI_IP:-<none>}/docs"
echo "  ADK UI:                   http://${ADK_IP:-<none>}"; sep
[[ $FAIL -eq 0 ]] && echo -e "\033[1;32mAll checks passed.\033[0m" || echo -e "\033[1;31mSome checks failed — see notes above.\033[0m"
SCRIPT
chmod +x gke_hackathon_validate.sh

# --- ai-svc quick repairs ---
NS=default
# 1) Recreate external LB service (port 80 -> targetPort 8080), in case LB is stale
kubectl -n "$NS" get svc ai-svc-external >/dev/null 2>&1 || {
  kubectl -n "$NS" expose deploy ai-svc --name=ai-svc-external --type=LoadBalancer --port=80 --target-port=8080
}
# 2) TEMP allow all namespaces to reach ai-svc:8080
cat <<YAML | kubectl apply -f - >/dev/null 2>&1 || true
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-all-to-ai-svc
  namespace: ${NS}
spec:
  podSelector:
    matchLabels:
      app: ai-svc
  policyTypes: ["Ingress"]
  ingress:
  - from:
    - namespaceSelector: {}
    ports:
    - port: 8080
      protocol: TCP
YAML

# --- Run validator ---
./gke_hackathon_validate.sh
EOF

ls
# Cleanup script for unnecessary hackathon files
rm -f *.log *.zip README-cloudshell.txt
rm -f fix_*.sh one-shot-*.sh troubleshoot_*.sh
rm -f adk_debug.sh adk_end_to_end.sh adk_fix_and_recheck.sh adk_fix_and_test.sh adk_fix_probe.sh adk_probe_bundle.sh adk_repair_and_test.sh adk_support_bundle.sh
rm -f ai-svc-finalize.sh ai-svc-finalize-simple.sh ai-svc-incluster-fix-and-test.sh ai-svc-internal-external-fix-and-test.sh ai-svc-probes-safe.sh ai-svc-tidy-fixed.sh ai-svc-tidy.sh
rm -f curl_retry_json.sh cluster_status_pro.sh deploy_copilot_04.sh
rm -f gcp_all_projects_health.sh gke_e2e_check_v2.sh gke_e2e_check_v3.sh gke_full_fix_and_check.sh gke_hackathon_validate.sh
ls
bash <<'EOF'
set -uo pipefail

# --- Env ---
export PROJECT_ID=gke-hackathon-471209
export REGION=asia-south1
export CLUSTER_NAME=online-boutique
export NAMESPACE=default
export USE_GKE_GCLOUD_AUTH_PLUGIN=True

# --- Auth/context (idempotent) ---
gcloud config set project "$PROJECT_ID" >/dev/null
gcloud container clusters get-credentials "$CLUSTER_NAME" --region "$REGION" >/dev/null 2>&1 || true

# --- Recreate a clean validator (short, focused) ---
cat > gke_hackathon_validate.sh <<'SCRIPT'
#!/usr/bin/env bash
set -u
PASS=0; FAIL=0
headline(){ echo -e "\n\033[1;36m== $* ==\033[0m"; }
ok(){ echo -e "  \033[1;32mPASS\033[0m $*"; PASS=$((PASS+1)); }
bad(){ echo -e "  \033[1;31mFAIL\033[0m $*"; FAIL=$((FAIL+1)); }
note(){ echo -e "  \033[0;33mNOTE\033[0m $*"; }
sep(){ echo "---------------------------------------------"; }

PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value core/project 2>/dev/null)}"
REGION="${REGION:-asia-south1}"
CLUSTER_NAME="${CLUSTER_NAME:-online-boutique}"
NAMESPACE="${NAMESPACE:-default}"
export USE_GKE_GCLOUD_AUTH_PLUGIN=True

headline "Environment & Access"
[[ -z "$PROJECT_ID" || "$PROJECT_ID" == "(unset)" ]] && bad "No PROJECT_ID set" || ok "Project: $PROJECT_ID"
ACCT=$(gcloud auth list --filter=status:ACTIVE --format="value(account)" 2>/dev/null || true)
[[ -n "$ACCT" ]] && ok "Active account: $ACCT" || bad "No active gcloud account"

headline "Get cluster credentials"
gcloud container clusters get-credentials "$CLUSTER_NAME" --region "$REGION" >/dev/null 2>&1 && ok "Connected to cluster: $CLUSTER_NAME ($REGION)" || bad "Cannot connect to cluster"

headline "Kubernetes health"
(kubectl version --client --output=yaml >/dev/null 2>&1 || kubectl version --output=yaml >/dev/null 2>&1) && ok "kubectl reachable" || bad "kubectl not working"
kubectl get ns >/dev/null 2>&1 && ok "API lists namespaces" || bad "Cannot list namespaces"
kubectl get nodes >/dev/null 2>&1 && ok "Nodes visible" || bad "Cannot list nodes"

headline "Online Boutique base app"
STORE_IP=$(kubectl -n "$NAMESPACE" get svc frontend-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
[[ -n "$STORE_IP" ]] && ok "frontend-external LB IP: $STORE_IP" || bad "No external IP for frontend-external"
kubectl -n "$NAMESPACE" get deploy frontend productcatalogservice >/dev/null 2>&1 && ok "Deployments present: frontend, productcatalogservice" || bad "Missing frontend/productcatalogservice"
if [[ -n "$STORE_IP" ]]; then
  CODE=$(curl -sS -o /tmp/store.html -w "%{http_code}" "http://$STORE_IP/")
  [[ "$CODE" =~ ^(200|301|302)$ ]] && ok "Store homepage reachable (HTTP $CODE)" || { bad "Store homepage not reachable (HTTP $CODE)"; note "Check frontend logs";}
fi

headline "AI microservice (ai-svc)"
AI_IP=$(kubectl -n "$NAMESPACE" get svc ai-svc-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
[[ -n "$AI_IP" ]] && ok "ai-svc-external LB IP: $AI_IP" || bad "No external IP for ai-svc-external"
if kubectl -n "$NAMESPACE" get deploy ai-svc >/dev/null 2>&1; then
  READY=$(kubectl -n "$NAMESPACE" get deploy ai-svc -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo 0)
  [[ "${READY:-0}" -ge 1 ]] && ok "ai-svc deployment ready ($READY/1)" || bad "ai-svc not ready"
else
  bad "ai-svc deployment not found"
fi
if [[ -n "$AI_IP" ]]; then
  CODE=$(curl -sS -m 10 -o /tmp/ai_health.json -w "%{http_code}" "http://$AI_IP/healthz" || true)
  if [[ "$CODE" == "200" ]] && jq -e '.ok==true' </tmp/ai_health.json >/dev/null 2>&1; then
    ok "ai-svc health OK"
  else
    bad "ai-svc /healthz failed (HTTP ${CODE:-000})"
    note "Logs: kubectl -n $NAMESPACE logs -l app=ai-svc --tail=200"
  fi
fi

headline "ADK agent"
ADK_IP=$(kubectl -n "$NAMESPACE" get svc adk-catalog-agent-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
[[ -n "$ADK_IP" ]] && ok "adk-catalog-agent-external LB IP: $ADK_IP" || bad "No external IP for adk-catalog-agent-external"
if kubectl -n "$NAMESPACE" get deploy adk-catalog-agent >/dev/null 2>&1; then
  READY=$(kubectl -n "$NAMESPACE" get deploy adk-catalog-agent -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo 0)
  [[ "${READY:-0}" -ge 1 ]] && ok "ADK deployment ready ($READY/1)" || bad "ADK deployment not ready"
else
  bad "ADK deployment not found"
fi
if [[ -n "$ADK_IP" ]]; then
  curl -sS "http://$ADK_IP/list-apps" -o /tmp/adk_apps.json || true
  if jq -e 'type=="array" and length>=1' </tmp/adk_apps.json >/dev/null 2>&1; then
    APP=$(jq -r '.[0]' </tmp/adk_apps.json)
    ok "ADK list-apps OK; using app: $APP"
  else
    APP=""; bad "ADK /list-apps returned unexpected result"
  fi
  if [[ -n "$APP" ]]; then
    SID="s$(date +%s)$RANDOM"
    curl -sS -X POST "http://$ADK_IP/apps/$APP/users/u1/sessions/$SID" \
      -H "Content-Type: application/json" -d '{"state":{"demo":true}}' -o /tmp/adk_session.json || true
    if jq -e '.id? // .session?.id?' </tmp/adk_session.json >/dev/null 2>&1; then
      ok "ADK session created"
    else
      curl -sS -X POST "http://$ADK_IP/apps/$APP/users/u1/sessions" \
        -H "Content-Type: application/json" \
        -d '{"session_id":"'"$SID"'","state":{"demo":true}}' \
        -o /tmp/adk_session.json || true
      jq -e '.id? // .session?.id?' </tmp/adk_session.json >/dev/null 2>&1 && ok "ADK session created" || { bad "ADK session create failed"; note "See /tmp/adk_session.json & ADK logs"; }
    fi
    curl -sN -X POST "http://$ADK_IP/run_sse" \
      -H "Content-Type: application/json" \
      -d '{"app_name":"'"$APP"'","user_id":"u1","session_id":"'"$SID"'","new_message":{"role":"user","parts":[{"text":"gift for a photographer under $200"}]},"streaming":false}' \
    | awk -v RS='' '/^[[:space:]]*data:/{out=$0; gsub(/^data: /,"",out); gsub(/\ndata: /,"\n",out); print out}' \
    | tail -n1 > /tmp/adk_last.json
    jq -e 'type=="object"' </tmp/adk_last.json >/dev/null 2>&1 && ok "ADK returned final JSON event" || { bad "ADK SSE parse produced no final JSON"; note "Check ADK logs"; }
  fi
fi

headline "In-cluster connectivity checks"
kubectl -n "$NAMESPACE" run netcheck --image=busybox:1.36 --restart=Never -it --rm \
  -- sh -c 'wget -qO- http://ai-svc:8080/healthz && echo' >/tmp/incluster_health.txt 2>/dev/null || true
grep -q '"ok":true' /tmp/incluster_health.txt && ok "In-cluster: ai-svc reachable (health OK)" || bad "In-cluster: cannot reach ai-svc"

headline "Summary"
echo "PASS: $PASS, FAIL: $FAIL"; sep
echo "URLs:"; echo "  Store (Online Boutique):  http://${STORE_IP:-<none>}"
echo "  AI service (Swagger):     http://${AI_IP:-<none>}/docs"
echo "  ADK UI:                   http://${ADK_IP:-<none>}"; sep
[[ $FAIL -eq 0 ]] && echo -e "\033[1;32mAll checks passed.\033[0m" || echo -e "\033[1;31mSome checks failed — see notes above.\033[0m"
SCRIPT
chmod +x gke_hackathon_validate.sh

# --- ai-svc quick repairs ---
NS=default
# 1) Recreate external LB service (port 80 -> targetPort 8080), in case LB is stale
kubectl -n "$NS" get svc ai-svc-external >/dev/null 2>&1 || {
  kubectl -n "$NS" expose deploy ai-svc --name=ai-svc-external --type=LoadBalancer --port=80 --target-port=8080
}
# 2) TEMP allow all namespaces to reach ai-svc:8080
cat <<YAML | kubectl apply -f - >/dev/null 2>&1 || true
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-all-to-ai-svc
  namespace: ${NS}
spec:
  podSelector:
    matchLabels:
      app: ai-svc
  policyTypes: ["Ingress"]
  ingress:
  - from:
    - namespaceSelector: {}
    ports:
    - port: 8080
      protocol: TCP
YAML

# --- Run validator ---
./gke_hackathon_validate.sh
EOF

ls
#!/usr/bin/env bash
set -euo pipefail
### ──────────────────────────────
### Config (edit if needed)
### ──────────────────────────────
REPO_GH="https://github.com/ibrahim1520/gke-online-boutique-ai.git"
REPO_DIR="gke-online-boutique-ai"
GKE_CLUSTER="online-boutique"
GKE_REGION="asia-south1"                  # Regional cluster
AR_REPO="boutique"                        # Artifact Registry repo name
AR_FORMAT="DOCKER"
AR_LOCATION="${GKE_REGION}"
MICRO_DIR="microservices-demo/src"        # Online Boutique services live here
AI_DIR="ai-svc"
ADK_DIR="adk-catalog-agent"
COPILOT_DIR="copilot"                     # Optional
K8S_DIR_ROOT="k8s"                        # Root k8s manifests for boutique
# Optional service names (used when patching/exposing)
FRONTEND_DEPLOY="frontend"
AI_DEPLOY="ai-svc"
ADK_DEPLOY="adk-catalog-agent"
COPILOT_DEPLOY="copilot"
### ──────────────────────────────
### Helper functions
### ──────────────────────────────
abort() { echo "❌ $*" >&2; exit 1; }
require() {   command -v "$1" >/dev/null 2>&1 || abort "Missing required command: $1"; }
header() { echo -e "\n\033[1m$*\033[0m"; }
ensure_project() {   PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)";   [[ -n "${PROJECT_ID}" && "${PROJECT_ID}" != "(unset)" ]] || abort "No active gcloud project configured. Run: gcloud config set project <PROJECT_ID>";   echo "${PROJECT_ID}"; }
ensure_api() {   local api="$1";   if ! gcloud services list --enabled --format="value(config.name)" | grep -q "^${api}$"; then     gcloud services enable "${api}";   fi; }
ensure_ar_repo() {   local project="$1" repo="$2" location="$3" format="$4";   if ! gcloud artifacts repositories describe "${repo}" --location="${location}" >/dev/null 2>&1; then     gcloud artifacts repositories create "${repo}"       --repository-format="${format}"       --location="${location}"       --description="Images for Smart Online Boutique on GKE";   fi; }
ensure_cluster() {   local cluster="$1" region="$2";   if ! gcloud container clusters describe "${cluster}" --region "${region}" >/dev/null 2>&1; then     gcloud container clusters create "${cluster}"       --region "${region}"       --release-channel="regular"       --machine-type="e2-standard-4"       --num-nodes="1"       --enable-autoscaling --min-nodes="1" --max-nodes="5"       --workload-pools="$(gcloud config get-value project).svc.id.goog";   fi;   gcloud container clusters get-credentials "${cluster}" --region "${region}"; }
docker_tag() {   local region="$1" project="$2" repo="$3" image="$4" tag="${5:-latest}";   echo "${region}-docker.pkg.dev/${project}/${repo}/${image}:${tag}"; }
build_and_push() {   local context="$1" img="$2";   local tag="$3";   header "🔧 Building & pushing ${img}";   gcloud builds submit "${context}" --tag "${tag}" --quiet; }
first_container_port() {   local deploy="$1";   kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[0].ports[0].containerPort}' 2>/dev/null || true; }
ensure_lb_service() {   local deploy="$1" svc="$2" port="$3" target_port="$4"; 
  if [[ -z "${target_port}" ]]; then     target_port="$(first_container_port "${deploy}")";   fi;   [[ -n "${target_port}" ]] || target_port="${port}";    if kubectl get svc "${svc}" >/dev/null 2>&1; then
    kubectl patch svc "${svc}" --type='merge' -p       "$(jq -nc --arg tp "${target_port}" --arg p "${port}" \
        '{spec:{type:"LoadBalancer", ports:[{port:($p|tonumber), targetPort:($tp|tonumber)}]}}')" >/dev/null;   else
    kubectl expose deployment "${deploy}"       --name "${svc}"       --type LoadBalancer       --port "${port}"       --target-port "${target_port}";   fi; }
wait_for_ready() {   local selector="$1" timeout="${2:-600}";   kubectl wait --for=condition=available deploy -l "${selector}" --timeout="${timeout}s" || true; }
wait_for_svc_ip() {   local svc="$1" timeout="${2:-600}" interval="10" waited="0";   while true; do     ip="$(kubectl get svc "${svc}" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)";     host="$(kubectl get svc "${svc}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)";     if [[ -n "${ip}" || -n "${host}" ]]; then       [[ -n "${ip}" ]] && echo "${ip}" || echo "${host}";       return 0;     fi;     (( waited += interval ));     if (( waited >= timeout )); then       echo "";       return 1;     fi;     sleep "${interval}";   done; }
patch_image_if_exists() {   local deploy="$1" container="$2" image="$3";   if kubectl get deploy "${deploy}" >/dev/null 2>&1; then
    if kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[*].name}' | grep -qw "${container}"; then       kubectl set image deploy/"${deploy}" "${container}"="${image}" --record;     else       local firstC;       firstC="$(kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[0].name}')";       kubectl set image deploy/"${deploy}" "${firstC}"="${image}" --record;     fi;   fi; }
### ──────────────────────────────
### 1) Clone repo
### ──────────────────────────────
header "📦 Cloning repository"
if [[ -d "${REPO_DIR}" ]]; then   (cd "${REPO_DIR}" && git fetch --all && git reset --hard origin/HEAD); else   git clone --depth=1 "${REPO_GH}" "${REPO_DIR}"; fi
#!/usr/bin/env bash
set -euo pipefail
### ──────────────────────────────
### Config (edit if needed)
### ──────────────────────────────
REPO_GH="https://github.com/ibrahim1520/gke-online-boutique-ai.git"
REPO_DIR="gke-online-boutique-ai"
GKE_CLUSTER="online-boutique"
GKE_REGION="asia-south1"                  # Regional cluster
AR_REPO="boutique"                        # Artifact Registry repo name
AR_FORMAT="DOCKER"
AR_LOCATION="${GKE_REGION}"
MICRO_DIR="microservices-demo/src"        # Online Boutique services live here
AI_DIR="ai-svc"
ADK_DIR="adk-catalog-agent"
COPILOT_DIR="copilot"                     # Optional
K8S_DIR_ROOT="k8s"                        # Root k8s manifests for boutique
# Optional service names (used when patching/exposing)
FRONTEND_DEPLOY="frontend"
AI_DEPLOY="ai-svc"
ADK_DEPLOY="adk-catalog-agent"
COPILOT_DEPLOY="copilot"
### ──────────────────────────────
### Helper functions
### ──────────────────────────────
abort() { echo "❌ $*" >&2; exit 1; }
require() {   command -v "$1" >/dev/null 2>&1 || abort "Missing required command: $1"; }
header() { echo -e "\n\033[1m$*\033[0m"; }
ensure_project() {   PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)";   [[ -n "${PROJECT_ID}" && "${PROJECT_ID}" != "(unset)" ]] || abort "No active gcloud project configured. Run: gcloud config set project <PROJECT_ID>";   echo "${PROJECT_ID}"; }
ensure_api() {   local api="$1";   if ! gcloud services list --enabled --format="value(config.name)" | grep -q "^${api}$"; then     gcloud services enable "${api}";   fi; }
ensure_ar_repo() {   local project="$1" repo="$2" location="$3" format="$4";   if ! gcloud artifacts repositories describe "${repo}" --location="${location}" >/dev/null 2>&1; then     gcloud artifacts repositories create "${repo}"       --repository-format="${format}"       --location="${location}"       --description="Images for Smart Online Boutique on GKE";   fi; }
ensure_cluster() {   local cluster="$1" region="$2";   if ! gcloud container clusters describe "${cluster}" --region "${region}" >/dev/null 2>&1; then     gcloud container clusters create "${cluster}"       --region "${region}"       --release-channel="regular"       --machine-type="e2-standard-4"       --num-nodes="1"       --enable-autoscaling --min-nodes="1" --max-nodes="5"       --workload-pools="$(gcloud config get-value project).svc.id.goog";   fi;   gcloud container clusters get-credentials "${cluster}" --region "${region}"; }
docker_tag() {   local region="$1" project="$2" repo="$3" image="$4" tag="${5:-latest}";   echo "${region}-docker.pkg.dev/${project}/${repo}/${image}:${tag}"; }
build_and_push() {   local context="$1" img="$2";   local tag="$3";   header "🔧 Building & pushing ${img}";   gcloud builds submit "${context}" --tag "${tag}" --quiet; }
first_container_port() {   local deploy="$1";   kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[0].ports[0].containerPort}' 2>/dev/null || true; }
ensure_lb_service() {   local deploy="$1" svc="$2" port="$3" target_port="$4"; 
  if [[ -z "${target_port}" ]]; then     target_port="$(first_container_port "${deploy}")";   fi;   [[ -n "${target_port}" ]] || target_port="${port}";    if kubectl get svc "${svc}" >/dev/null 2>&1; then
    kubectl patch svc "${svc}" --type='merge' -p       "$(jq -nc --arg tp "${target_port}" --arg p "${port}" \
        '{spec:{type:"LoadBalancer", ports:[{port:($p|tonumber), targetPort:($tp|tonumber)}]}}')" >/dev/null;   else
    kubectl expose deployment "${deploy}"       --name "${svc}"       --type LoadBalancer       --port "${port}"       --target-port "${target_port}";   fi; }
wait_for_ready() {   local selector="$1" timeout="${2:-600}";   kubectl wait --for=condition=available deploy -l "${selector}" --timeout="${timeout}s" || true; }
wait_for_svc_ip() {   local svc="$1" timeout="${2:-600}" interval="10" waited="0";   while true; do     ip="$(kubectl get svc "${svc}" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)";     host="$(kubectl get svc "${svc}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)";     if [[ -n "${ip}" || -n "${host}" ]]; then       [[ -n "${ip}" ]] && echo "${ip}" || echo "${host}";       return 0;     fi;     (( waited += interval ));     if (( waited >= timeout )); then       echo "";       return 1;     fi;     sleep "${interval}";   done; }
patch_image_if_exists() {   local deploy="$1" container="$2" image="$3";   if kubectl get deploy "${deploy}" >/dev/null 2>&1; then
    if kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[*].name}' | grep -qw "${container}"; then       kubectl set image deploy/"${deploy}" "${container}"="${image}" --record;     else       local firstC;       firstC="$(kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[0].name}')";       kubectl set image deploy/"${deploy}" "${firstC}"="${image}" --record;     fi;   fi; }
### ──────────────────────────────
### 1) Clone repo
### ──────────────────────────────
header "📦 Cloning repository"
if [[ -d "${REPO_DIR}" ]]; then   (cd "${REPO_DIR}" && git fetch --all && git reset --hard origin/HEAD); else   git clone --depth=1 "${REPO_GH}" "${REPO_DIR}"; fi
#!/usr/bin/env bash
set -euo pipefail
### ──────────────────────────────
### Config (edit if needed)
### ──────────────────────────────
REPO_GH="https://github.com/ibrahim1520/gke-online-boutique-ai.git"
REPO_DIR="gke-online-boutique-ai"
GKE_CLUSTER="online-boutique"
GKE_REGION="asia-south1"                  # Regional cluster
AR_REPO="boutique"                        # Artifact Registry repo name
AR_FORMAT="DOCKER"
AR_LOCATION="${GKE_REGION}"
MICRO_DIR="microservices-demo/src"        # Online Boutique services live here
AI_DIR="ai-svc"
ADK_DIR="adk-catalog-agent"
COPILOT_DIR="copilot"                     # Optional
K8S_DIR_ROOT="k8s"                        # Root k8s manifests for boutique
# Optional service names (used when patching/exposing)
FRONTEND_DEPLOY="frontend"
AI_DEPLOY="ai-svc"
ADK_DEPLOY="adk-catalog-agent"
COPILOT_DEPLOY="copilot"
### ──────────────────────────────
### Helper functions
### ──────────────────────────────
abort() { echo "❌ $*" >&2; exit 1; }
require() {   command -v "$1" >/dev/null 2>&1 || abort "Missing required command: $1"; }
header() { echo -e "\n\033[1m$*\033[0m"; }
ensure_project() {   PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)";   [[ -n "${PROJECT_ID}" && "${PROJECT_ID}" != "(unset)" ]] || abort "No active gcloud project configured. Run: gcloud config set project <PROJECT_ID>";   echo "${PROJECT_ID}"; }
ensure_api() {   local api="$1";   if ! gcloud services list --enabled --format="value(config.name)" | grep -q "^${api}$"; then     gcloud services enable "${api}";   fi; }
ensure_ar_repo() {   local project="$1" repo="$2" location="$3" format="$4";   if ! gcloud artifacts repositories describe "${repo}" --location="${location}" >/dev/null 2>&1; then     gcloud artifacts repositories create "${repo}"       --repository-format="${format}"       --location="${location}"       --description="Images for Smart Online Boutique on GKE";   fi; }
ensure_cluster() {   local cluster="$1" region="$2";   if ! gcloud container clusters describe "${cluster}" --region "${region}" >/dev/null 2>&1; then     gcloud container clusters create "${cluster}"       --region "${region}"       --release-channel="regular"       --machine-type="e2-standard-4"       --num-nodes="1"       --enable-autoscaling --min-nodes="1" --max-nodes="5"       --workload-pools="$(gcloud config get-value project).svc.id.goog";   fi;   gcloud container clusters get-credentials "${cluster}" --region "${region}"; }
docker_tag() {   local region="$1" project="$2" repo="$3" image="$4" tag="${5:-latest}";   echo "${region}-docker.pkg.dev/${project}/${repo}/${image}:${tag}"; }
build_and_push() {   local context="$1" img="$2";   local tag="$3";   header "🔧 Building & pushing ${img}";   gcloud builds submit "${context}" --tag "${tag}" --quiet; }
first_container_port() {   local deploy="$1";   kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[0].ports[0].containerPort}' 2>/dev/null || true; }
ensure_lb_service() {   local deploy="$1" svc="$2" port="$3" target_port="$4"; 
  if [[ -z "${target_port}" ]]; then     target_port="$(first_container_port "${deploy}")";   fi;   [[ -n "${target_port}" ]] || target_port="${port}";    if kubectl get svc "${svc}" >/dev/null 2>&1; then
    kubectl patch svc "${svc}" --type='merge' -p       "$(jq -nc --arg tp "${target_port}" --arg p "${port}" \
        '{spec:{type:"LoadBalancer", ports:[{port:($p|tonumber), targetPort:($tp|tonumber)}]}}')" >/dev/null;   else
    kubectl expose deployment "${deploy}"       --name "${svc}"       --type LoadBalancer       --port "${port}"       --target-port "${target_port}";   fi; }
wait_for_ready() {   local selector="$1" timeout="${2:-600}";   kubectl wait --for=condition=available deploy -l "${selector}" --timeout="${timeout}s" || true; }
wait_for_svc_ip() {   local svc="$1" timeout="${2:-600}" interval="10" waited="0";   while true; do     ip="$(kubectl get svc "${svc}" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)";     host="$(kubectl get svc "${svc}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)";     if [[ -n "${ip}" || -n "${host}" ]]; then       [[ -n "${ip}" ]] && echo "${ip}" || echo "${host}";       return 0;     fi;     (( waited += interval ));     if (( waited >= timeout )); then       echo "";       return 1;     fi;     sleep "${interval}";   done; }
patch_image_if_exists() {   local deploy="$1" container="$2" image="$3";   if kubectl get deploy "${deploy}" >/dev/null 2>&1; then
    if kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[*].name}' | grep -qw "${container}"; then       kubectl set image deploy/"${deploy}" "${container}"="${image}" --record;     else       local firstC;       firstC="$(kubectl get deploy "${deploy}" -o jsonpath='{.spec.template.spec.containers[0].name}')";       kubectl set image deploy/"${deploy}" "${firstC}"="${image}" --record;     fi;   fi; }
### ──────────────────────────────
### 1) Clone repo
### ──────────────────────────────
header "📦 Cloning repository"
if [[ -d "${REPO_DIR}" ]]; then   (cd "${REPO_DIR}" && git fetch --all && git reset --hard origin/HEAD); else   git clone --depth=1 "${REPO_GH}" "${REPO_DIR}"; fi
#!/usr/bin/env bash
# deploy_gke_online_boutique_ai.sh
# Idempotent deploy script for: github.com/ibrahim1520/gke-online-boutique-ai
# Usage: paste into Cloud Shell and run: bash deploy_gke_online_boutique_ai.sh
set -euo pipefail
IFS=$'\n\t'
# --------- Configuration (edit if you need different names) ----------
REPO="https://github.com/ibrahim1520/gke-online-boutique-ai.git"
REPO_DIR="${HOME}/gke-online-boutique-ai"
GKE_CLUSTER="${GKE_CLUSTER:-online-boutique}"
GKE_REGION="${GKE_REGION:-asia-south1}"
PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value core/project 2>/dev/null || true)}"
ARTIFACT_REPO="${ARTIFACT_REPO:-gke-online-boutique-ai-repo}"
ARTIFACT_LOCATION="${ARTIFACT_LOCATION:-asia-south1}"
NAMESPACE="${NAMESPACE:-default}"
# Services / folders to build (will skip if folder not present)
SERVICES=( "microservices-demo" "ai-svc" "adk-catalog-agent" "copilot" "copilot-service" "copilot-v0_4" )
# --------- Sanity checks ----------
if [[ -z "$PROJECT_ID" ]]; then   echo "ERROR: No GCP project set. Run 'gcloud config set project <PROJECT_ID>' first.";   exit 1; fi
echo "Project: $PROJECT_ID"
echo "Cluster: $GKE_CLUSTER (region: $GKE_REGION)"
echo "Artifact Registry: $ARTIFACT_REPO (location: $ARTIFACT_LOCATION)"
echo "Repo URL: $REPO"
echo
# --------- Authenticate & enable APIs ----------
echo "Authenticating gcloud and enabling required APIs..."
gcloud auth login --brief >/dev/null 2>&1 || true
gcloud config set project "$PROJECT_ID" >/dev/null
gcloud services enable container.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com compute.googleapis.com --quiet
# --------- Clone or update repo ----------
if [[ -d "$REPO_DIR/.git" ]]; then   echo "Repo already cloned at $REPO_DIR — pulling latest...";   git -C "$REPO_DIR" fetch --all --quiet;   git -C "$REPO_DIR" reset --hard origin/main || git -C "$REPO_DIR" reset --hard origin/master || true; else   echo "Cloning repository...";   git clone --depth=1 "$REPO" "$REPO_DIR"; fi
nano move_to_github.sh
chmod +x move_to_github.sh
./move_to_github.sh
nano move_to_github.sh
chmod +x move_to_github.sh
./move_to_github.sh
nano move_to_github.sh
chmod +x move_to_github.sh
./move_to_github.sh
nano move_to_github.sh
chmod +x move_to_github.sh
./move_to_github.sh
nano move_to_github.sh
chmod +x move_to_github.sh
./move_to_github.sh
