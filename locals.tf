locals {
  task_name = "wagtail-${var.wagtail_instance_id}"

  ssm_key_prefix  = "/wagtail/${var.environment_name}/${var.wagtail_instance_id}"
  ssm_oidc_secret = "${local.ssm_key_prefix}/oidc_secret"

  # Days must be one of: 0 1 3 5 7 14 30 60 90 120 150 180 365 400 545 731 1096 1827 2192 2557 2922 3288 3653
  wagtail_log_retention_days    = var.environment_name == "production" ? 365 : 14
  cloudfront_log_retention_days = var.environment_name == "production" ? 365 : 14

  # Media S3 requires the CloudFront distribution (bootstrap_step >= 1) for the /media/* behaviour and OAC bucket policy.
  enable_media_s3   = var.enable_media_s3 && var.bootstrap_step >= 1
  media_bucket_name = var.media_bucket_name != "" ? var.media_bucket_name : "${local.task_name}-media-${var.environment_name}"

  enable_ai        = var.enable_ai && var.bootstrap_step >= 2
  ai_task_name     = "${local.task_name}-ai"
  ai_port          = 8001
  ai_desired_count = coalesce(var.ai_desired_count, var.desired_count)
  # Target group names are limited to 32 characters.
  ai_target_group_name = "ai-${var.wagtail_instance_id}"
  ai_service_paths     = ["/mcp", "/mcp/*", "/search/ai/*"]

  bedrock_region = coalesce(var.bedrock_region, data.aws_region.current.region)
  # "eu.anthropic.claude-haiku-5-5" -> "anthropic.claude-haiku-5-5".
  ai_claude_foundation_model = replace(var.ai_claude_model, "/^(eu|us|apac|jp|au|global)\\./", "")

  enable_cloudfront_access_log_delivery            = var.enable_cloudfront_access_logs && var.bootstrap_step >= 1
  enable_cloudfront_waf                            = var.enable_cloudfront_waf && var.bootstrap_step >= 1
  cloudfront_access_logs_log_group_name            = "${local.task_name}-cf-access-logs"
  cloudfront_access_logs_delivery_source_name      = substr("${local.task_name}-cf-logs-src", 0, 60)
  cloudfront_access_logs_delivery_destination_name = substr("${local.task_name}-cf-logs-dst", 0, 60)
  cloudfront_viewer_request_function_name          = substr("${local.task_name}-viewer-request", 0, 64)
  cloudfront_waf_name                              = substr("${local.task_name}-cf-waf", 0, 60)

  # Dashboards and alarms read the ECS service, which exists from bootstrap_step 2.
  enable_monitoring_resources = var.enable_monitoring && var.bootstrap_step >= 2

  # No Common, Linux or SQLi rule sets: their pattern matching blocked editors'
  # ordinary content (SVG icons, style attributes, ../ links, code samples), and
  # Django already escapes output and parameterises queries.
  waf_managed_rule_groups = [
    {
      name        = "AWSManagedRulesAmazonIpReputationList"
      vendor_name = "AWS"
      priority    = 10
      metric_name = "amazonIpReputation"
      count_rules = []
    },
    {
      name        = "AWSManagedRulesKnownBadInputsRuleSet"
      vendor_name = "AWS"
      priority    = 20
      metric_name = "knownBadInputs"
      # They look for Java and React server exploits in bodies, which this app
      # doesn't run, and block guidance that quotes one, such as a Log4j string.
      count_rules = ["JavaDeserializationRCE_BODY", "Log4JRCE_BODY", "ReactJSRCE_BODY"]
    },
  ]
  # Not counted by the site-wide limit:
  # - assets, since one page view loads many. Media only when CloudFront serves
  #   it from S3; otherwise every media request reaches gunicorn.
  # - the admin, which needs sign-in and makes many background calls (autosave,
  #   previews, choosers), so editors sharing an office IP would hit the limit.
  #   Its sign-in and password reset pages stay under form_rate_limit.
  # Matched case-sensitively, like CloudFront's path patterns and Django, so
  # /MEDIA/ or /ADMIN/ (which reach the app) are still counted.
  waf_site_limit_exempt_prefixes = concat(
    ["static", "admin"],
    local.enable_media_s3 ? [replace(var.media_s3_location, ".", "\\.")] : [],
  )
  waf_site_limit_exempt_regex = "^/(${join("|", local.waf_site_limit_exempt_prefixes)})/"
  # Sign-in, password and email-sending forms. Matched lowercased, so case
  # variants count too.
  waf_form_paths_regex = "^/(login/|_util/login/|_util/authenticate_with_password/|admin/login/|admin/password_reset/|accounts/|feedback/?$|page-feedback/)"
  waf_log_group_name   = "aws-waf-logs-${local.task_name}"

  database_username = sensitive(random_password.sql_master_username.result)
  database_password = sensitive(random_password.sql_master_password.result)
  database_name     = sensitive("db${random_password.sql_database_name.result}")

  # From task_cpu, not the image: on Fargate os.cpu_count() reports the host's CPUs.
  web_concurrency = coalesce(var.web_concurrency, max(1, floor(var.task_cpu / 512)))

  wagtail_variables = merge(
    { WEB_CONCURRENCY = tostring(local.web_concurrency) },
    var.wagtail_variables,
    {
      DOMAIN                       = var.wagtail_domain
      BASE_URL                     = "https://${var.wagtail_domain}"
      DATABASE_NAME                = local.database_name
      DATABASE_USER                = local.database_username
      DATABASE_HOST                = aws_rds_cluster.db.endpoint
      LOG_LEVEL                    = var.log_level
      TRUST_PROXY                  = "true"
      TOKEN_EXPIRES_IN             = tostring(var.token_expires_in)
      DEFAULT_LANGUAGE             = "en-GB"
      SMTP_HOST                    = "127.0.0.1"
      SMTP_PORT                    = "2525"
      SMTP_SECURE                  = "false"
      SMTP_TLS_REJECT_UNAUTHORIZED = "false"
      DJANGO_SETTINGS_MODULE       = var.django_settings_module
    },
    # Media served from the same origin via the /media/* CloudFront behaviour,
    # so MEDIA_S3_CUSTOM_DOMAIN is the site domain (img-src 'self' already covers it).
    local.enable_media_s3 ? {
      MEDIA_S3_BUCKET        = local.media_bucket_name
      MEDIA_S3_REGION        = data.aws_region.current.region
      MEDIA_S3_CUSTOM_DOMAIN = var.wagtail_domain
      MEDIA_S3_LOCATION      = var.media_s3_location
    } : {},
    # On every container: the site also indexes on publish and embeds search questions.
    local.enable_ai ? {
      FEATURE_AI                     = "true"
      CONTENT_INDEX_EMBEDDINGS       = "bedrock"
      CONTENT_INDEX_EMBEDDING_REGION = local.bedrock_region
      AI_CLAUDE                      = "bedrock"
      AI_CLAUDE_MODEL                = var.ai_claude_model
      AI_CLAUDE_REGION               = local.bedrock_region
      AI_DAILY_TOKEN_BUDGET          = tostring(var.ai_daily_token_budget)
    } : {},
    # Only from bootstrap_step 3, when the viewer request function overwrites
    # true-client-ip; before that a client could set its own and dodge rate limits.
    # Not tied to enable_ai: the feedback form's limit reads it too.
    var.bootstrap_step >= 3 ? { CLIENT_IP_HEADER = "true-client-ip" } : {}
  )

  # Dashboard usage
  wagtail_escaped_domain = join("\\.", split(".", var.wagtail_domain))
}

resource "aws_secretsmanager_secret" "secret_key" {
  name        = "${local.ssm_key_prefix}/secret_key"
  description = "Django SECRET_KEY for ${local.task_name}"
}

resource "aws_secretsmanager_secret_version" "secret_key" {
  secret_id     = aws_secretsmanager_secret.secret_key.id
  secret_string = random_password.wagtail-secret-key.result

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "random_password" "wagtail-secret-key" {
  length  = 24
  special = false
  upper   = false

  lifecycle {
    ignore_changes = [
      length,
      special,
      upper,
    ]
  }
}
