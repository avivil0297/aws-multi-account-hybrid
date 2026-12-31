#!/usr/bin/env bash
# Subscribe the CloudFront distribution (+ its WAF web ACL, + the Route 53 zone) to the
# CloudFront flat-rate FREE plan through the PricingPlanManager API. Idempotent.
# Env (set by stack 06-edge): DIST_ARN, ACL_ARN, ZONE_ARN, AWS_PROFILE.
set -euo pipefail
: "${DIST_ARN:?}" "${ACL_ARN:?}" "${ZONE_ARN:?}"

existing=$(aws pricing-plan-manager list-subscriptions --region us-east-1 --output json \
  | DIST="$DIST_ARN" python3 -c 'import json,os,sys; d=json.load(sys.stdin); print(sum(os.environ["DIST"] in json.dumps(s) for s in d.get("subscriptionSummaries", d.get("subscriptions", []))))')
if [ "$existing" -gt 0 ]; then
  echo "flat-rate plan: distribution already subscribed, nothing to do"
  exit 0
fi

# Route 53 zone is optional in the plan; retry without it if the API refuses it.
if ! aws pricing-plan-manager create-subscription --region us-east-1 \
      --plan-family CloudFront --plan-tier FREE --approval-mode IMMEDIATE \
      --resource-arns "$DIST_ARN" "$ACL_ARN" "$ZONE_ARN" --output json; then
  echo "retrying without the Route 53 zone (after 20 s, the API throttles)" >&2
  sleep 20
  aws pricing-plan-manager create-subscription --region us-east-1 \
    --plan-family CloudFront --plan-tier FREE --approval-mode IMMEDIATE \
    --resource-arns "$DIST_ARN" "$ACL_ARN" --output json
fi
echo "flat-rate plan: FREE subscription created"
