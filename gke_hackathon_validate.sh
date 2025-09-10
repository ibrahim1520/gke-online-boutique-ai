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
