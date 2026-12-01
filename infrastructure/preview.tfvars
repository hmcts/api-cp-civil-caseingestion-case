api_mgmt_rg   = "rg-sps-platform-preview"
api_mgmt_name = "sps-api-mgmt-preview"

# Consumer subscriptions (subscriptions.tf, as in courtschedule): each consumer gets its own
# API-scoped APIM subscription, owned by the shared 'amp-subscriptions' user, and its key is
# stored in this Key Vault as amp-apim-sub-preview-<consumer>-<api>-primary-key.
subscription_key_vault_name = "kvspsplatformpreview"
create_subscription_user    = true

apim_product = {
  name                  = "cp-civil-caseingestion"
  subscription_required = true
  subscriptions_limit   = 20
  approval_required     = false
  published             = true
  # APIM attaches the administrators group to every new product itself (see sbox.tfvars).
  product_access_control_groups = ["developers", "guests"]
}

# Preview uses external-entra-id's stg tenant and its amp-api-cpci app there
# (external-entra-id #66, renamed from amp-api-caseingestion in #70), not the sbox one.
entra_tenant_id = "db827888-77df-4707-b3d9-24a3dfe32889"
entra_client_id = "6ce2737c-86bc-4e5c-8399-e3986c598879"

# Preview fronts SIT (demo does not connect to CP): public URL https://sps-api-mgmt.preview.api.hmcts.net/amp/cpci/v1/...,
# backend sitamp01, the SIT ingress of the service (ns-sit-amp-01).
# required_roles: read or write lets a caller in; write_roles: POST /cases also needs app.write
# (policies/write-operation-policy.xml; ADR 003 in service-cp-civil-caseingestion-case).
apis = {
  v1 = {
    openapi_spec_path   = "../src/main/resources/openapi/v1/openapi.yml"
    name                = "api-common-platform-cpci-interface-v1"
    display_name        = "Civil Case Ingestion Case API (cpci) v1"
    path                = "amp/cpci/v1"
    service_host        = "ccp-marketplace.sit.nl.cjscp"
    service_path        = "/cpci/v1"
    revision            = "1"
    required_roles      = ["app.read", "app.write"]
    write_roles         = ["app.write"]
    try_it_auth_headers = true
    consumers           = ["amp-enforcement-external-client"]
  }
}

# No entra_token_helper: the token helper is sandbox only.

# CP token exchange (ADR 004): the service sits behind the oauth gateway on SIT, which needs a CP token. APIM
# validates the caller's token (and app.write for POST), then swaps it for a CP token for the cpci publisher.
token_exchange = {
  tenant_id = "e2995d11-9947-4e78-9de6-d44e0603518e" # CP nonlive (mdv), serves SIT
  audience  = "3cf73396-7f30-480e-9c77-a218fc86138f" # spn_amp_api_cpci_publisher (mdv)
  # "<external consumer client ID>" = "<CP-access app client ID>"
  client_map = {
    "e5b947ce-a761-4373-a437-2e21447d4808" = "7b4c0825-444b-42fd-a2a1-08316b566194" # amp-test-external-client (stg) => amp-cpaccess-consumer-preview
    "cfc4d419-ff0f-472e-859f-bce653826b84" = "7b4c0825-444b-42fd-a2a1-08316b566194" # amp-enforcement-external-client (stg) => amp-cpaccess-consumer-preview
  }
  reject_unmapped = true
}
