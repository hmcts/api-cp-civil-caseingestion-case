api_mgmt_rg   = "rg-sps-platform-sbox"
api_mgmt_name = "sps-api-mgmt-sbox"

apim_product = {
  name                  = "cp-civil-caseingestion"
  subscription_required = true
  subscriptions_limit   = 20
  approval_required     = false
  published             = true
  # APIM attaches the administrators group to every new product itself, so it is not listed here.
  # Listing it makes the first apply fail ("already exists") and needs an import on every rebuild.
  product_access_control_groups = ["developers", "guests"]
}

entra_tenant_id = "d44f885c-4fac-47bf-afde-d7d861ec4d7b"
entra_client_id = "6474e0e1-d2b3-4383-a7d0-5253c8dc9ff4"

# One APIM API per major API version (openapi/v1, then v2, ...), all in the same product, so
# callers keep one subscription key across versions. Public URL: amp/cpci/v<N>/...; the service
# serves the same version under /v<N> behind the /cpci route.
apis = {
  v1 = {
    # The source spec is modular ($ref to paths/ and schemas/). Terraform reads it with file(),
    # so terraform-infra.yaml bundles each version folder in place before Terraform runs.
    openapi_spec_path = "../src/main/resources/openapi/v1/openapi.yml"
    # Explicit, because every version shares the spec's info.title.
    name           = "api-common-platform-case-interface-v1"
    display_name   = "Civil Case Ingestion Case API (cpci) v1"
    path           = "amp/cpci/v1"
    service_host   = "ccp-marketplace.dev.nl.cjscp"
    service_path   = "/cpci/v1"
    revision       = "1"
    required_roles = ["app.read", "app.write"]
    write_roles    = ["app.write"]
    # Pre-filled Authorization and Accept boxes in the portal's Try it (see apis.tf).
    try_it_auth_headers = true
  }
}

# Lets clients get a token with their own credentials in the sandbox portal (see entra-token.tf).
entra_token_helper = {
  app_insights_logger_name = "sps-api-mgmt-sbox-logger"
}

# CP token exchange (ADR 004): the service sits behind the oauth gateway on dev, which needs a CP token. APIM
# validates the caller's token (and app.write for POST), then swaps it for a CP token for the cpci publisher.
token_exchange = {
  tenant_id = "e2995d11-9947-4e78-9de6-d44e0603518e" # CP nonlive (mdv)
  audience  = "3cf73396-7f30-480e-9c77-a218fc86138f" # spn_amp_api_cpci_publisher (mdv), cpp-terraform-federation-credentials #70
  # "<external consumer client ID>" = "<CP-access app client ID>"
  client_map = {
    "378a2954-c99b-4f8d-a35b-e0e70ecd3ea5" = "6e2b811a-29f0-40a3-9af8-2ad42c62d0cd" # amp-test-external-client => amp-cpaccess-consumer-poc-sbox
    "f550dab8-8103-42fe-931b-f03bf80185ef" = "6e2b811a-29f0-40a3-9af8-2ad42c62d0cd" # amp-enforcement-external-client => amp-cpaccess-consumer-poc-sbox
  }
  reject_unmapped = true
}
