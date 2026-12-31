# Lovely network IaC - orchestration.
#   make up      : 10 -> 20 -> day0 -> 30 -> 40 -> verify
#   make sleep   : end of day. Destroy VPN (30) + hub/TGW (10), stop the firewall and remove the Israel test VM (20).
#   make wake-aws: AWS only (hub + site + DR), no firewall/VPN: for app work after the PAYG trial.
#   make wake    : start of day. Rebuild 10, start 20, re-run day0, rebuild 30, re-apply 40.
#   make stop    : stop only the firewall (VPN/TGW keep billing - prefer `sleep`)
#   make start   : start it again
#   make down    : destroy everything. With pan_license_mode=payg (tfvars) it just runs;
#                  with byol it is BLOCKED unless FORCE_DESTROY_FIREWALL=yes (shared license).
# Run with: AWS_PROFILE=lovely-net make up   (profile = deployer role, see bootstrap output)

TF        ?= terraform
SHELL     := /bin/bash
BACKEND   := $(CURDIR)/backend.hcl
PAN_KEY   ?= $(HOME)/.ssh/lovely-pan
TUNNEL_HTTPS ?= 8443
TUNNEL_SSH   ?= 2222
PY        ?= $(if $(wildcard .venv/bin/python),$(CURDIR)/.venv/bin/python,python3)
STATE_BUCKET := $(shell sed -n 's/^bucket *= *"\(.*\)"/\1/p' $(BACKEND) 2>/dev/null)
export TF_VAR_state_bucket := $(STATE_BUCKET)
# DR image tag = hash of the files in the image (scripts/dr-image.sh); stack 80-dr runs that tag
export TF_VAR_dr_image_tag := $(shell ./scripts/dr-image.sh tag 2>/dev/null)

STACKS := 05-dns 06-edge 07-registry 10-hub 20-israel-site 30-s2s-vpn 40-pan-config 50-it-network 55-it-storage 57-it-golden-ami 60-devops-network 70-site 80-dr

out = $$(cd stacks/$(1) && $(TF) output -raw $(2))
pan_api_key = $$(aws secretsmanager get-secret-value --region eu-central-1 \
                --secret-id lovely/israel-pan/api-key --query SecretString --output text)

.PHONY: check init-% plan-% apply-% up down stop start sleep wake wake-aws day0 verify fmt validate tunnel tunnel-close gui dr-image golden-ami

check:
	@test -f $(BACKEND) || { echo "backend.hcl missing - copy backend.hcl.example after bootstrap"; exit 1; }
	@aws sts get-caller-identity --query Arn --output text | grep -q lovely-network-tf \
	  || { echo "Not running as lovely-network-tf. Use AWS_PROFILE=lovely-net"; exit 1; }

init-%:
	cd stacks/$* && $(TF) init -input=false -reconfigure \
	  -backend-config=$(BACKEND) -backend-config="key=network/$*.tfstate"

plan-%: init-%
	@if [ "$*" = "40-pan-config" ]; then $(MAKE) -s tunnel && export PANOS_API_KEY=$(pan_api_key); fi; \
	cd stacks/$* && $(TF) plan -input=false -out=tfplan

apply-%:
	@if [ "$*" = "40-pan-config" ]; then $(MAKE) -s tunnel && export PANOS_API_KEY=$(pan_api_key); fi; \
	cd stacks/$* && $(TF) apply -input=false tfplan && rm -f tfplan

# PAN management is reached only through EICE tunnels (no public inbound rule):
#   localhost:$(TUNNEL_HTTPS) -> PAN 443, localhost:$(TUNNEL_SSH) -> PAN 22
tunnel: init-20-israel-site
	@PAN_INSTANCE_ID=$(call out,20-israel-site,pan_instance_id) \
	  PAN_MGMT_IP=$(call out,20-israel-site,pan_mgmt_private_ip) \
	  JUMP_INSTANCE_ID=$(call out,20-israel-site,test_instance_id) \
	  HTTPS_PORT=$(TUNNEL_HTTPS) SSH_PORT=$(TUNNEL_SSH) ./scripts/pan-tunnel.sh open

tunnel-close:
	@./scripts/pan-tunnel.sh close

gui: tunnel
	@echo "PAN GUI: https://localhost:$(TUNNEL_HTTPS)  (user admin; password: aws secretsmanager get-secret-value --region eu-central-1 --secret-id lovely/israel-pan/admin-password --query SecretString --output text)"

day0: tunnel
	$(PY) scripts/pan_day0.py --host 127.0.0.1 --https-port $(TUNNEL_HTTPS) --ssh-port $(TUNNEL_SSH) --key $(PAN_KEY) \
	  --license-mode $(call out,20-israel-site,pan_license_mode)

up: check
	$(MAKE) plan-10-hub apply-10-hub
	$(MAKE) plan-50-it-network apply-50-it-network
	$(MAKE) plan-60-devops-network apply-60-devops-network
	$(MAKE) plan-20-israel-site apply-20-israel-site
	$(MAKE) day0
	$(MAKE) plan-30-s2s-vpn apply-30-s2s-vpn
	$(MAKE) plan-40-pan-config apply-40-pan-config
	@echo "Waiting 90s for IKE + BGP to converge..."; sleep 90
	$(MAKE) verify

stop: check init-20-israel-site
	cd stacks/20-israel-site && $(TF) apply -input=false -auto-approve -var pan_running=false -target=aws_ec2_instance_state.pan

start: check init-20-israel-site
	cd stacks/20-israel-site && $(TF) apply -input=false -auto-approve -var pan_running=true -target=aws_ec2_instance_state.pan

# Daily cost control for BYOL: the firewall is only stopped (never destroyed), everything
# billed per hour around it is destroyed. Stack 40 state is kept: the config lives on the
# firewall disk, and `wake` re-applies 40 so the IKE peers/PSKs follow the new VPN.
sleep: check
	-@./scripts/pan-tunnel.sh close
	$(MAKE) init-30-s2s-vpn
	cd stacks/30-s2s-vpn && $(TF) destroy -input=false
	$(MAKE) init-20-israel-site
	@# full (not -target) apply so the test VM's SG rules and EICE go away cleanly; you confirm with yes
	cd stacks/20-israel-site && $(TF) apply -var pan_running=false -var enable_test_instance=false
	$(MAKE) init-80-dr
	cd stacks/80-dr && $(TF) destroy -input=false
	$(MAKE) init-70-site
	cd stacks/70-site && $(TF) destroy -input=false
	$(MAKE) init-60-devops-network
	cd stacks/60-devops-network && $(TF) destroy -input=false
	$(MAKE) init-50-it-network
	cd stacks/50-it-network && $(TF) destroy -input=false
	$(MAKE) init-10-hub
	cd stacks/10-hub && $(TF) destroy -input=false

wake: check
	@rm -f $(HOME)/.ssh/known_hosts_lovely # test instances get new host keys on every rebuild (see ~/.ssh/config)
	$(MAKE) plan-10-hub apply-10-hub
	$(MAKE) plan-50-it-network apply-50-it-network
	$(MAKE) plan-60-devops-network apply-60-devops-network
	$(MAKE) init-20-israel-site
	cd stacks/20-israel-site && $(TF) apply -input=false -auto-approve -var pan_running=true
	$(MAKE) day0
	$(MAKE) plan-30-s2s-vpn apply-30-s2s-vpn
	$(MAKE) plan-40-pan-config apply-40-pan-config
	@echo "Waiting 90s for IKE + BGP to converge..."; sleep 90
	$(MAKE) verify

# AWS side only (no Israel site, VPN or firewall): for site / S3 / IT work, no firewall cost.
wake-aws: check
	$(MAKE) plan-10-hub apply-10-hub
	$(MAKE) plan-70-site apply-70-site
	$(MAKE) dr-image
	$(MAKE) plan-80-dr apply-80-dr

# Build + push the DR image to ECR (07-registry, persistent) only if this version is missing.
dr-image: check init-07-registry
	./scripts/dr-image.sh push $(call out,07-registry,dr_repository_url)

# CISO 11: build the golden AMI now (IT account, profile lovely-net-it; ~30-45 min incl. the
# image test on a fresh instance). Needs stacks 10 + 50 up (private build subnet, NAT for SSM/dnf).
golden-ami: check init-57-it-golden-ami
	@arn=$(call out,57-it-golden-ami,pipeline_arn); \
	img=$$(aws imagebuilder start-image-pipeline-execution --profile lovely-net-it \
	  --image-pipeline-arn $$arn --query imageBuildVersionArn --output text) || exit 1; \
	echo "Building $$img"; \
	while :; do \
	  s=$$(aws imagebuilder get-image --profile lovely-net-it --image-build-version-arn $$img --query image.state.status --output text); \
	  echo "$$(date +%T) $$s"; \
	  case $$s in AVAILABLE) break;; FAILED|CANCELLED) \
	    aws imagebuilder get-image --profile lovely-net-it --image-build-version-arn $$img --query image.state.reason --output text; exit 1;; esac; \
	  sleep 60; done; \
	aws imagebuilder get-image --profile lovely-net-it --image-build-version-arn $$img \
	  --query 'image.outputResources.amis[].[region,image,name]' --output text

# 40 is not destroyed against the device (the VM is about to go away) - just forget its state.
# Destroying a licensed BYOL firewall burns one activation of the shared auth code.
down: check init-20-israel-site
	@# Guard on what is DEPLOYED (state output), not on tfvars: an old deployment has no output = byol.
	@# No firewall in the state (AWS-only day, make wake-aws) = nothing to protect.
	@if ! (cd stacks/20-israel-site && $(TF) state list 2>/dev/null | grep -qx aws_instance.pan); then mode=none; \
	else mode=$$(cd stacks/20-israel-site && $(TF) output -raw pan_license_mode 2>/dev/null | grep -xE 'payg|byol' || echo byol); fi; \
	echo "Deployed firewall license mode: $$mode"; \
	[ "$$mode" = "payg" ] || [ "$$mode" = "none" ] || [ "$(FORCE_DESTROY_FIREWALL)" = "yes" ] || { \
	  echo "Refusing: the firewall uses the shared BYOL license and cannot be released."; \
	  echo "Use 'make sleep' for daily savings. To really destroy: make down FORCE_DESTROY_FIREWALL=yes"; \
	  exit 1; }
	$(MAKE) init-40-pan-config
	@# read line by line: xargs strips the quotes in keys like panos_ike_gateway.aws["1"] and the rm fails silently
	cd stacks/40-pan-config && $(TF) state list | while IFS= read -r a; do $(TF) state rm "$$a"; done
	@cd stacks/40-pan-config && left=$$($(TF) state list | wc -l) && [ "$$left" -eq 0 ] || { echo "stack 40 state still has $$left entries"; exit 1; }
	$(MAKE) init-30-s2s-vpn
	cd stacks/30-s2s-vpn && $(TF) destroy -input=false
	$(MAKE) init-20-israel-site
	@# Turn termination protection off ONLY if the firewall exists: a targeted apply on an
	@# empty state would CREATE it (found 2026-12-04 before an AWS-only make down).
	cd stacks/20-israel-site && \
	  if $(TF) state list | grep -qx aws_instance.pan; then \
	    $(TF) apply -input=false -auto-approve -var protect_firewall=false -target=aws_instance.pan; fi && \
	  $(TF) destroy -input=false -var protect_firewall=false
	$(MAKE) init-80-dr
	cd stacks/80-dr && $(TF) destroy -input=false
	$(MAKE) init-70-site
	cd stacks/70-site && $(TF) destroy -input=false
	$(MAKE) init-60-devops-network
	cd stacks/60-devops-network && $(TF) destroy -input=false
	$(MAKE) init-50-it-network
	cd stacks/50-it-network && $(TF) destroy -input=false
	$(MAKE) init-10-hub
	cd stacks/10-hub && $(TF) destroy -input=false

verify: init-30-s2s-vpn init-10-hub tunnel
	PAN_HOST=127.0.0.1:$(TUNNEL_HTTPS) \
	VPN_ID=$(call out,30-s2s-vpn,vpn_connection_id) \
	TGW_RT_ID=$(call out,10-hub,tgw_default_route_table_id) \
	PANOS_API_KEY=$(pan_api_key) \
	./scripts/verify.sh

fmt:
	$(TF) fmt -recursive

validate:
	@for s in $(STACKS); do (cd stacks/$$s && $(TF) init -backend=false -input=false >/dev/null && $(TF) validate) || exit 1; done
