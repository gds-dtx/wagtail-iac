resource "aws_ssm_parameter" "wagtail-oidc-secret" {
  count = var.create_ssm_parameters ? 1 : 0
  name  = local.ssm_oidc_secret
  type  = "SecureString"
  value = "NotSet"

  lifecycle {
    ignore_changes = [value]
  }
}
