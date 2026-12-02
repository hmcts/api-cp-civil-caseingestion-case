---
name: deploy-api
description: Deploy this API (and its service-cp-civil-caseingestion-case) end to end to dev (APIM sandbox) or SIT (APIM preview) — Entra, federation, APIM Terraform, release, cp-vp-aks-deploy, pipeline 434, the CJSCPPUID Key Vault mapping (pipeline 550) and the smoke test. Use whenever someone wants to deploy, promote or onboard the API to an environment, set up a new caller, or asks "how do we get this to dev/SIT", "which pipeline", "why 403 CALLER_NOT_ONBOARDED / BACKEND_FORBIDDEN", even if they don't say "skill".
---

# Deploy the API to dev or SIT

The API reaches callers through Azure API Management (APIM). APIM sends each call to the Spring Boot
service in AKS, and the service forwards it to the CP context (`cpp-context-staging-prosecutors-civil`).
Seven repositories own a piece of that path. This skill gives the order, the exact values and the checks
for **dev** and **SIT**, as done for CIMD-4175 (Nov 2026).

Full story, with every PR and the reasons: Confluence runbook
https://hmcts.atlassian.net/wiki/spaces/DATAIN/pages/391775615/CPCI-new-API-runbook

## Rules

- **Never** put a client secret, subscription key or token in a file, PR, chat or log. The person runs those
  commands in their own terminal. Client ids, tenant ids and CP user ids are identifiers. They're fine.
- Shared repos (`external-entra-id`, `azure-github-federation-config`, `cpp-terraform-federation-credentials`)
  hold other teams' config. Change one entry, open the PR, and let the owners review it. Don't self-merge.
- Read every Terraform plan before anything is applied. If it shows more than your change, stop and ask.
- Only the person can run Azure DevOps pipelines (434, 550) and approve applies. Give them the exact values.

## Environments

| | Dev | SIT |
| --- | --- | --- |
| Public URL | `https://sandbox.api.hmcts.net/amp/cpci/v1` | `https://sps-api-mgmt.preview.api.hmcts.net/amp/cpci/v1` |
| APIM instance / tfvars | `sps-api-mgmt-sbox` / `infrastructure/sbox.tfvars` | `sps-api-mgmt-preview` / `infrastructure/preview.tfvars` |
| Entra tenant (callers) | sbox `d44f885c-4fac-47bf-afde-d7d861ec4d7b` | stg `db827888-77df-4707-b3d9-24a3dfe32889` |
| API app (audience) | `amp-api-caseingestion` `6474e0e1-d2b3-4383-a7d0-5253c8dc9ff4` | `amp-api-cpci` `6ce2737c-86bc-4e5c-8399-e3986c598879` |
| Test caller `amp-test-external-client` | `378a2954-c99b-4f8d-a35b-e0e70ecd3ea5` (`app.read` only) | `e5b947ce-a761-4373-a437-2e21447d4808` (`app.read` only: POST gets 403) |
| Enforcement caller `amp-enforcement-external-client` | `f550dab8-8103-42fe-931b-f03bf80185ef` (`app.read` + `app.write`) | `cfc4d419-ff0f-472e-859f-bce653826b84` (`app.read` + `app.write` on `amp-api-cpci`) |
| Token the service checks (`AUTH_TENANT_ID` / `AUTH_AUDIENCE`) | CP token after APIM's swap: CP nonlive `e2995d11-9947-4e78-9de6-d44e0603518e` / `spn_amp_api_cpci_publisher` `3cf73396-7f30-480e-9c77-a218fc86138f` | CP token after APIM's swap: CP nonlive / the same `spn_amp_api_cpci_publisher` `3cf73396-…` |
| APIM backend (`service_host`) | `ccp-marketplace.dev.nl.cjscp` (oauth gateway `auth01`) | `ccp-marketplace.sit.nl.cjscp` (oauth gateway `auth01`) |
| Deploy branch / env file | `env/dev` / `services/service-cp-civil-caseingestion-case/dev.yml` | `env/sit` / `services/service-cp-civil-caseingestion-case/sit.yml` |
| Cluster / namespace | `K8-DEV-CS01-CL01` / `ns-dev-amp-01` | `K8-SIT-CS01-CL01` / `ns-sit-amp-01` |
| Pipeline 434 stack / cpbackendenv | `devamp01` / `steccm64` | `sitamp01` / `sitccm01` |
| Image | draft `0.0.0-<commit>_<time>` (merge to `main`) | release `X.Y.Z_<time>` (GitHub release) |
| CJSCPPUID vault / CP user | `KV-DEV-CCM-01` / `ac2ea2e7-a4ea-4151-ba21-dd8a0568dc97` | `KV-SIT-CCM-01` / `463b33a1-1dec-4d1c-ae55-07369f43451a` |

**APIM demo** (`infrastructure/demo.tfvars`, `https://sps-api-mgmt.demo.api.hmcts.net/amp/cpci/v1`) is also
registered and routes to SIT. It **doesn't connect to CP yet**, so SIT callers use **preview**. Demo is planned
to become the SIT entry point later. Keep `demo.tfvars` in step with `preview.tfvars`.

## Write role (POST needs `app.write`)

Since 30 Nov 2026 dev and SIT both separate reading from submitting (ADR 003 in the service repo).
Dev: external-entra-id #80, api #21, cp-vp-aks-deploy #178, cpp-terraform-federation-credentials #68.

| Layer | Setting | Effect |
| --- | --- | --- |
| Entra (`apps.yaml`) | role `app.write` on the API app; grant it only to callers that submit | Token carries `roles: [app.read, app.write]` |
| APIM (`<env>.tfvars`, `apis.v1`) | `required_roles = ["app.read", "app.write"]`, `write_roles = ["app.write"]` (`write_operations` defaults to `["post-cases"]`) | Operation policy `policies/write-operation-policy.xml` on `post-cases`: 403 "This operation needs the app.write role." |
| Service (`<env>.yml`) | `AUTH_ROLES: "app.read,app.write"`, `AUTH_WRITE_ROLES: "app.write"` (service ≥ 1.1.0) | `POST /v{N}/cases` without it → `403 MISSING_WRITE_ROLE`, never forwarded to CP |

Order, so no caller is locked out partway: **Entra roles first**, then the service image (empty
`AUTH_WRITE_ROLES` keeps the old behaviour), then APIM, then the `<env>.yml` settings + pipeline 434.
`AUTH_WRITE_ROLES` must be a subset of `AUTH_ROLES` or the pod won't start. Callers need a **new token**
after a role is granted. Rollback: empty `write_roles` and `AUTH_WRITE_ROLES`, no code revert.

In `tfvars`, keep comments **above** `apis = {`, not inside the block: a comment line splits the
`terraform fmt` alignment groups and fails the Terraform Precheck.

## CP token swap (dev since 1 Dec 2026, SIT since 2 Dec 2026)

Dev services sit behind the istio **oauth gateway** (`auth01`, cp-vp-aks-deploy #163), which only accepts a token
from the CP nonlive tenant (issuer check only). APIM sandbox therefore swaps the caller's token (ADR 004, plan 008 in
the service repo; copied from slc, courtschedule #231):

1. The API policy validates the caller's token (`extJwt`). The `post-cases` write check runs **before** `<base />`,
   because the swap replaces `Authorization`.
2. `token_exchange` in `sbox.tfvars` drives the shared `token-exchange` fragment: `client_map` maps the caller's
   `azp` to a CP-access app; APIM signs in as it (managed identity, no secret) and gets a CP token for
   `audience` = our CP publisher. `reject_unmapped = true` gives an unmapped caller 403.
3. The service validates the CP token (`AUTH_TENANT_ID` = CP nonlive, `AUTH_AUDIENCE` = the publisher). The caller it
   sees is the CP-access app `amp-cpaccess-consumer-poc-sbox` `6e2b811a-…`, so `CIVIL-6e2b811a-…` is the mapping.

| Piece | Where |
| --- | --- |
| CP publisher `spn_amp_api_cpci_publisher` (roles app.read, app.write) | `cpp-terraform-federation-credentials` `vars/mdv.tfvars` `spn_publishers`, pipeline 550 `mdv` |
| Grant to the CP-access app | same file, `spn_external_consumers["amp-cpaccess-consumer-poc-sbox"].publisher_permissions` |
| CP-access app itself | `central-app-registration` (one per APIM instance, shared by every API) |
| CJSCPPUID for the CP-access app | `vars/dev.tfvars` `cjscppuid_mappings`, pipeline 550 `dev` |
| Publisher client id | `az ad app list --display-name spn_amp_api_cpci_publisher` (CP nonlive login), or `KV-MDV-CCM-01` `spn-amp-api-cpci-publisher-id` |

**A new sbox caller** needs: its client id → `6e2b811a-…` in `client_map` (api repo), and the Entra grant on
`amp-api-caseingestion`. No new CJSCPPUID mapping: every caller is `6e2b811a-…` after the swap.

**Shared CP-access app:** every CP token carries the same roles, so only APIM separates `app.read` from
`app.write`; the service's write check always passes on dev.

**Cutover rule:** APIM (`token_exchange`, `service_host`) and the service (`AUTH_TENANT_ID`/`AUTH_AUDIENCE`, oauth
gateway) switch together. Interim without a swap: `ingressGateway: apps` in the service's `services_values.yml`
block (back to `ingress01`).

**SIT differences** (api #25, cp-vp-aks-deploy #182, federation #72): the CP-access app is
`amp-cpaccess-consumer-preview` `7b4c0825-…` (granted in `mdv.tfvars`, mapped in `vars/sit.tfvars` to `463b33a1-…`);
the same CP tenant and publisher; `service_host = "ccp-marketplace.sit.nl.cjscp"`. On `env/sit` the oauth gateway is
**opt-in** (`ingressGateway: oauth`, default `apps`), the reverse of `env/dev`. Demo has no swap (doesn't reach CP).

## Dev checklist

- [ ] 1. API repo merged to `main` → package `0.0.0-<commit>` published (Build and Publish DRAFT).
- [ ] 2. Service builds against it; merge to `main` → image tag from the **Wait-ACR-Copy** log line
      `Resolved real tag from ADO logs: …`.
- [ ] 3. `external-entra-id`, `tenants/sbox/config/apps.yaml`: the API app with roles `app.read` and `app.write`, and each caller granted what it needs (see Write role).
- [ ] 4. `azure-github-federation-config`, `app-registrations.yaml`: the API repo's two subjects under **DTS AMp Sandbox**:
      `repo:hmcts@22817111/api-cp-civil-caseingestion-case@1461309431:pull_request` and `…:ref:refs/heads/main`.
- [ ] 5. API repo Actions variables `AZURE_CLIENT_ID_SBOX`, `AZURE_SUBSCRIPTION_SBOX`, `AZURE_SUBSCRIPTION_ID_SBOX`,
      `TFSTATE_STORAGE_ACCOUNT_NONPROD`. Copy them from `api-cp-crime-schedulingandlisting-courtschedule`
      (`gh variable get … | gh variable set …`). They aren't secrets.
- [ ] 6. `sbox.tfvars` → PR plan adds only → merge applies → `curl …/amp/cpci/v1/submissions/<uuid>` gives `401`.
- [ ] 7. `cp-vp-aks-deploy` PR into `env/dev`: name in `vp-config/apps_to_deploy`, block in
      `vp-config/services_values.yml`, `dev.yml` with `AUTH_*` (including `AUTH_WRITE_ROLES`) and `PUBLIC_BASE_URL`.
- [ ] 8. Pipeline 434 (values below). Pod `2/2 Running`.
- [ ] 9. CJSCPPUID mapping for the caller (`vars/dev.tfvars`) + pipeline 550, as below.
- [ ] 10. Subscription key in the [sandbox portal](https://amp-portal.sandbox.api.hmcts.net), then the smoke test.

## SIT checklist (after dev works)

- [ ] 1. `external-entra-id`, `tenants/stg/config/apps.yaml`: the API app (in stg it's named `amp-api-cpci`, #70) and grant each caller.
      Renaming an app there recreates it with a **new client id**, so update `preview.tfvars`, `demo.tfvars` and `sit.yml` after.
      The ids are in Key Vault `kvspsextidaat` (`entra-app-<name>-client-id`). People with only the nonlive
      directory can't read it, so ask Ashok Nannuri or platops.
- [ ] 2. Federation: the same two subjects under **DTS AMp Preview** (and **DTS AMp Demo**). It takes about 5 minutes
      after the merge before Azure accepts the login (`AADSTS700213` until then).
- [ ] 3. Variables `AZURE_CLIENT_ID_PREVIEW`, `AZURE_SUBSCRIPTION_PREVIEW`, `AZURE_SUBSCRIPTION_ID_PREVIEW`
      (and `_DEMO`), copied from courtschedule.
- [ ] 4. `preview.tfvars`: stg tenant, `entra_client_id` = the stg API app, `service_host = "sitamp01-appgw.sit.nl.cjscp"`.
      The plan adds 6 for a new environment, and sbox and demo show no changes.
- [ ] 5. **Releases.** API: GitHub release `vX.Y.Z` → package `X.Y.Z`. Service: depend on `X.Y.Z` (the release gate
      `validateApiSpecVersions` rejects draft versions, ADR 002 in the service repo), merge, then GitHub release
      `vX.Y.Z` → image `X.Y.Z_<time>` from the release run's Wait-ACR-Copy log.
- [ ] 6. `cp-vp-aks-deploy` PR into **`env/sit`**: **all three** of `apps_to_deploy`, the `services_values.yml`
      block (release tag) and `sit.yml` (`AUTH_TENANT_ID` stg, `AUTH_AUDIENCE` = stg API app,
      `AUTH_ROLES: "app.read,app.write"`, `AUTH_WRITE_ROLES: "app.write"` (see Write role), `PUBLIC_BASE_URL: https://sps-api-mgmt.preview.api.hmcts.net/amp/cpci/v1`).
- [ ] 7. Pipeline 434 with the SIT values. The cluster is **CL01**, not CL02.
- [ ] 8. CJSCPPUID mapping in `vars/sit.tfvars` (`KV-SIT-CCM-01` / `RG-SIT-KV-CCM-01`) + pipeline 550.
      **Find the SIT user id with the query below. Don't copy dev's.**
- [ ] 9. Subscription key on the preview product. There's no self-service without a portal account, so ask the AMp team.
- [ ] 10. Smoke test against the preview URL with a stg token.

## Pipeline 434 (deploy to AKS)

https://dev.azure.com/hmcts-cpp/cpp-apps/_build?definitionId=434. Set every field. The defaults point at STE,
and the `env/sit` branch's `cpbackendenv` default (`steccm64`) is wrong for SIT.

| Field | Dev | SIT |
| --- | --- | --- |
| Branch | `env/dev` | `env/sit` |
| Environment | `dev` | `sit` |
| CP Backend Target Environment | `steccm64` | `sitccm01` |
| Stack | `devamp01` | `sitamp01` |
| Cluster | `K8-DEV-CS01-CL01` | `K8-SIT-CS01-CL01` |
| `delete_ns` | **unticked** | **unticked** |

The pipeline redeploys every service in `apps_to_deploy`, not just yours. A service missing from that file is
skipped silently, and the run is still green.

Check the pod (on the VPN):
```bash
kubectl --context K8-SIT-CS01-CL01 get pods -n ns-sit-amp-01 | grep caseingestion   # or K8-DEV-CS01-CL01 / ns-dev-amp-01
# no context yet:
az aks get-credentials -g RG-SIT-CS01-CL01 -n K8-SIT-CS01-CL01 --subscription e6b5053b-4c38-4475-a835-a025aeb3d8c7 \
  && kubelogin convert-kubeconfig -l azurecli
```

## CJSCPPUID mapping (cpp-terraform-federation-credentials + pipeline 550)

The service reads each caller's CP user from Key Vault secret `CIVIL-<caller client id>`. If it's missing, the
call fails with `403 CALLER_NOT_ONBOARDED`. The secret comes from `cjscppuid_mappings` in
`vars/<env>.tfvars` (dev: PR #58; SIT: PRs #63 and #64):

```hcl
cjscppuid_key_vault = { name = "KV-SIT-CCM-01", resource_group = "RG-SIT-KV-CCM-01" }
cjscppuid_mappings = {
  "e5b947ce-a761-4373-a437-2e21447d4808" = "463b33a1-1dec-4d1c-ae55-07369f43451a"   # caller client id = CP user id
}
```

**A merge doesn't apply it.** The pipeline has `trigger: none`. Run pipeline 550 by hand:
https://dev.azure.com/hmcts-cpp/cpp-apps/_build?definitionId=550&_a=summary. Never use the defaults: they run
against every environment, including prp, prd and mpd, and apply other teams' drift.

| Field | Value |
| --- | --- |
| Branch | `main` |
| `tfversion` | default (`1.13.3`) |
| `overrideAction` | `apply` |
| `targetResources` | `azurerm_key_vault_secret.cjscppuid_mapping["<caller client id>"]`. Several: **comma-separated, one line, no spaces, no `[ ]` around the list** (the template splits on commas and puts the value unquoted in `[[ … ]]`; a space gives "line 12: conditional binary operator expected"). Keys starting with a letter can drop their quotes (`a.b[cpci],c.d[cpci]`); keys starting with a digit, such as client ids, **must keep them** ("Index key must be followed by a closing bracket" otherwise) |
| `planEnvironments` | one line, box cleared first: `[{platform: nonlive, environments: [sit]}]`. Multi-line or leftovers give "Mapping values are not allowed" / "did not find expected ',' or ']'" |

**Before approving:**
1. Stage **Terraform Plan (nonlive)** has only the job **Terraform plan <env>**.
2. The end of its plan log shows only your `cjscppuid_mapping[…]` line, as `will be created` or `will be updated in-place`.
3. The summary is `1 to add, 0 to change, 0 to destroy` (new) or `0 to add, 1 to change, 0 to destroy` (changed).
4. Anything else (for example `azurerm_api_management_api.apis["slc"]` drift) → reject.

The PR's own plan isn't targeted, so it does show that drift. Judge the approval on the run's plan. After the
apply, wait 5 minutes before testing, because the service caches a found mapping for 300 s.

**Finding the CP user.** CP accepts a user whose role has `CIVIL_CASE` / `GrantAccess`. The user is
`civilcase@hmcts.gov`, but its **id differs per environment**. Run this in that environment's usersgroups viewstore:
```sql
select distinct u.id, u.email, r.label
from cpp_permission p
join cpp_role_permission rp on rp.permission_id = p.id
join cpp_role r on r.id = rp.role_id
join cpp_user_role ur on ur.role_id = r.id
join cpp_user u on u.id = ur.user_id
where p.object = 'CIVIL_CASE' and p.action = 'GrantAccess';
```
To read submissions back (GET), the CP user must also pass CP's prosecuting-authority check, added in
CIMD-4110. One of its groups must be Legal Advisers, Court Administrators or Court Associate, or carry the
submission's `prosecuting_authority`. Groups come through roles:
`cpp_user_role` → `cpp_group_role` → `cpp_group`. `cpp_user_group` is now `historical_cpp_user_group`.

## Smoke test (the person's own terminal)

```bash
# SIT. For dev use the sandbox token helper and URL: see Step 8 of the runbook.
export SIT_BASE=https://sps-api-mgmt.preview.api.hmcts.net/amp/cpci/v1      # no trailing slash
RESP=$(curl -s -X POST "https://login.microsoftonline.com/db827888-77df-4707-b3d9-24a3dfe32889/oauth2/v2.0/token" \
  -d grant_type=client_credentials -d client_id="$SIT_CLIENT_ID" -d client_secret="$SIT_CLIENT_SECRET" \
  -d scope="6ce2737c-86bc-4e5c-8399-e3986c598879/.default")
export SIT_TOKEN=$(echo "$RESP" | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')
curl -s -w '\n%{http_code}\n' -H "Authorization: Bearer $SIT_TOKEN" -H "Ocp-Apim-Subscription-Key: $SIT_SUB_KEY" \
  -H "Accept: application/vnd.hmcts.cjs.cpci-submission-details+json" "$SIT_BASE/submissions/00000000-0000-0000-0000-000000000001"
```

| Result | Meaning |
| --- | --- |
| `404 NOT_FOUND` (unknown id) | The whole chain works: token, APIM, pod, Key Vault mapping, CP |
| `POST /cases` → `202` with `statusURL` on the right public URL | Submit works, and `PUBLIC_BASE_URL` is right |
| `401` "JWT token failed CNP validation" / "Missing CNP Authorization header." | Token wrong or missing (APIM) |
| `POST /cases` → `403` "This operation needs the app.write role." | Caller has only `app.read` (expected for the test client). APIM refused it |
| `403 MISSING_WRITE_ROLE` | Same, refused by the service (APIM without `write_roles`, or a direct call) |
| `401` when you expected `403` | `$SIT_TOKEN` holds an AADSTS error, not a token (wrong secret for that client id). Check `echo "${#SIT_TOKEN} ${SIT_TOKEN:0:3}"` shows about 1300 and `eyJ`. Each client uses its own secret; scope and subscription key stay the same |
| `403 CALLER_NOT_ONBOARDED` | No `CIVIL-<caller>` secret yet (pipeline 550 not applied, or still cached) |
| `403 BACKEND_FORBIDDEN` | CP refused the mapped user: wrong id for this environment, or no `CIVIL_CASE` |
| `400` "The prosecutor information does not match" | CP user isn't in a group for that prosecutor (see above) |
| `404` "No mapping for POST /v1/cases/" (pod log) | Trailing slash in the URL |
| APIM `5xx` | APIM can't reach the backend host. Check the ingress and appgw directly on the VPN |

Read the pod log for a call by its `traceId`:
```bash
kubectl --context K8-SIT-CS01-CL01 logs -n ns-sit-amp-01 deploy/caseingestion-case -c springboot-app --since=15m | grep <traceId>
```

## Pitfalls seen so far

- Dependabot auto-merges even with failing checks, because `main` has no required checks. Check `main` builds before a release.
- The service release workflow uses the organisation secret `HMCTS_CP_ADO_PAT`. It isn't in the repo's secret
  list, but it works. Don't "fix" it to `HMCTS_ADO_PAT`.
- `env/sit`: pipeline 434 with `K8-SIT-CS01-CL02` fails ("No value found at secret/terraform/sit/K8-SIT-CS01-CL02/…").
- `external-entra-id` applies sbox → stg → prod in order. A failing sbox stage (even another team's change) stops
  stg: check the run's Staging PlanApply before testing.
- CI's PMD rule set forbids `var` (UseExplicitTypes) in the service, although the local build passes.
- APIM demo returns 502 on `demo.api.hmcts.net`. Use the `sps-api-mgmt.<env>.api.hmcts.net` hosts.
