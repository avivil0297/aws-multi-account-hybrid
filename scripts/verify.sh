#!/usr/bin/env bash
# [READ-ONLY] End-to-end checks: AWS tunnel telemetry, TGW routes, PAN BGP.
# Env: AWS_PROFILE (lovely-net), PANOS_API_KEY, PAN_HOST, VPN_ID, TGW_RT_ID (Makefile sets them)
set -euo pipefail

echo "== AWS: VPN tunnel status (lab p.28) =="
aws ec2 describe-vpn-connections --region us-east-1 --vpn-connection-ids "$VPN_ID" \
  --query 'VpnConnections[0].VgwTelemetry[].[OutsideIpAddress,Status,AcceptedRouteCount,StatusMessage]' --output table

echo "== AWS: TGW route table - Israel prefix learned via BGP? =="
aws ec2 search-transit-gateway-routes --region us-east-1 --transit-gateway-route-table-id "$TGW_RT_ID" \
  --filters Name=type,Values=propagated \
  --query 'Routes[].[DestinationCidrBlock,State,TransitGatewayAttachments[0].ResourceType]' --output table

op() { curl -sk --fail -G "https://${PAN_HOST}/api/" -H "X-PAN-KEY: ${PANOS_API_KEY}" \
        --data-urlencode type=op --data-urlencode "cmd=$1"; }

echo "== PAN: IPsec SAs (lab p.27) =="
op "<show><vpn><ipsec-sa></ipsec-sa></vpn></show>" | grep -oE '<(name|gateway|remote)>[^<]*' | sed 's/<//' || true

echo "== PAN: BGP peers =="
op "<show><routing><protocol><bgp><peer></peer></bgp></protocol></routing></show>" \
  | grep -oE '<entry peer="[^"]*"|<status>[^<]*' | sed 's/<entry peer=/peer /;s/<status>/  status: /' || true

echo "== PAN: BGP routes in RIB =="
op "<show><routing><route><type>bgp</type></route></routing></show>" \
  | grep -oE '<destination>[^<]*|<nexthop>[^<]*|<flags>[^<]*' | sed 's/<[a-z]*>//' | paste - - - || true
