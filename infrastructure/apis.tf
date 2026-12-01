locals {
  api_specs = {
    for api_key, api in var.apis :
    api_key => yamldecode(file(api.openapi_spec_path))
  }

  # Declared only in the copy imported into APIM, so the portal's Try it shows them as
  # pre-filled boxes. The spec itself is untouched: header parameters there would change
  # the generated interface the service implements.
  try_it_headers = [
    {
      name        = "Authorization"
      in          = "header"
      required    = true
      description = "Bearer token from Get an Entra access token (sandbox)."
      schema      = { type = "string", default = "Bearer <access_token>" }
    },
    {
      name     = "Accept"
      in       = "header"
      required = false
      schema   = { type = "string", default = "application/json" }
    },
  ]

  http_methods = ["get", "put", "post", "delete", "patch", "head", "options"]

  import_specs = {
    for api_key, api in var.apis :
    api_key => api.try_it_auth_headers ? yamlencode(merge(local.api_specs[api_key], {
      paths = {
        for path, item in local.api_specs[api_key].paths : path => merge(
          { for key, value in item : key => value if !contains(local.http_methods, key) },
          {
            for method, operation in item : method => merge(operation, {
              parameters = concat(try(operation.parameters, []), local.try_it_headers)
            }) if contains(local.http_methods, method)
          }
        )
      }
    })) : file(api.openapi_spec_path)
  }
}

module "apis" {
  for_each = var.apis

  source = "git::https://github.com/hmcts/cnp-module-api-mgmt-api.git?ref=master"

  api_mgmt_rg   = var.api_mgmt_rg
  api_mgmt_name = var.api_mgmt_name
  product_id    = module.product.product_id

  revision = each.value.revision

  display_name = coalesce(
    try(each.value.display_name, null),
    try(local.api_specs[each.key].info.title, null),
    each.key
  )

  name = coalesce(
    try(each.value.name, null),
    lower(replace(
      coalesce(
        try(local.api_specs[each.key].info.title, null),
        each.key
      ),
      "/[^0-9A-Za-z-]/",
      "-"
    ))
  )

  path = coalesce(
    try(each.value.path, null),
    lower(replace(each.key, "/[^0-9A-Za-z-]/", "-"))
  )

  api_description = try(local.api_specs[each.key].info.description, null)

  protocols             = each.value.protocols
  service_url           = "https://${each.value.service_host}.org.uk${each.value.service_path}"
  subscription_required = each.value.subscription_required
  api_type              = each.value.api_type

  swagger_url    = local.import_specs[each.key]
  content_format = "openapi"
}

resource "azurerm_api_management_api_policy" "api_policy" {
  for_each = var.apis

  api_name            = module.apis[each.key].name
  api_management_name = var.api_mgmt_name
  resource_group_name = var.api_mgmt_rg

  xml_content = templatefile("${path.module}/policies/api-policy.xml", {
    tenant_id      = var.entra_tenant_id
    client_id      = var.entra_client_id
    required_roles = each.value.required_roles

    # CP token exchange through the shared token-exchange fragment (see variables.tf). Off when null.
    token_exchange                 = var.token_exchange != null
    token_exchange_tenant_id       = try(var.token_exchange.tenant_id, "")
    token_exchange_audience        = try(var.token_exchange.audience, "")
    token_exchange_client_map      = try(var.token_exchange.client_map, {})
    token_exchange_reject_unmapped = try(var.token_exchange.reject_unmapped, false)
  })

  depends_on = [module.apis]
}

locals {
  # One operation policy per write operation of each API that sets write_roles.
  write_operation_policies = {
    for pair in flatten([
      for api_key, api in var.apis : [
        for operation_id in api.write_operations : {
          api_key      = api_key
          operation_id = operation_id
          write_roles  = api.write_roles
        }
      ] if length(api.write_roles) > 0
    ]) : "${pair.api_key}:${pair.operation_id}" => pair
  }
}

# Write operations (POST /cases) also need one of write_roles, as well as the API-wide required_roles.
resource "azurerm_api_management_api_operation_policy" "write_operation_policy" {
  for_each = local.write_operation_policies

  api_name            = module.apis[each.value.api_key].name
  api_management_name = var.api_mgmt_name
  resource_group_name = var.api_mgmt_rg
  operation_id        = each.value.operation_id

  xml_content = templatefile("${path.module}/policies/write-operation-policy.xml", {
    tenant_id   = var.entra_tenant_id
    client_id   = var.entra_client_id
    write_roles = each.value.write_roles
  })

  depends_on = [azurerm_api_management_api_policy.api_policy]
}
