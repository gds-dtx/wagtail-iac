resource "aws_wafv2_web_acl" "cloudfront" {
  count    = local.enable_cloudfront_waf ? 1 : 0
  provider = aws.us-east-1

  name        = local.cloudfront_waf_name
  description = "Managed WAF rules for the ${var.wagtail_domain} CloudFront distribution"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }


  # The app's own limits are per process, so this is the one to rely on.
  # Its action ignores waf_monitor_mode, which is for the managed rule groups.
  dynamic "rule" {
    for_each = local.enable_ai ? [1] : []

    content {
      name     = "ai-rate-limit"
      priority = 5

      action {
        dynamic "block" {
          for_each = var.ai_rate_limit_action == "block" ? [1] : []
          content {
            custom_response {
              response_code = 429
            }
          }
        }

        dynamic "count" {
          for_each = var.ai_rate_limit_action == "count" ? [1] : []
          content {}
        }
      }

      statement {
        rate_based_statement {
          limit                 = var.ai_rate_limit
          aggregate_key_type    = "IP"
          evaluation_window_sec = 300

          scope_down_statement {
            or_statement {
              dynamic "statement" {
                for_each = ["/mcp", "/search/ai/"]

                content {
                  byte_match_statement {
                    search_string         = statement.value
                    positional_constraint = "STARTS_WITH"

                    field_to_match {
                      uri_path {}
                    }

                    text_transformation {
                      priority = 0
                      type     = "URL_DECODE"
                    }

                    text_transformation {
                      priority = 1
                      type     = "LOWERCASE"
                    }
                  }
                }
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "cloudfront-aiRateLimit"
        sampled_requests_enabled   = true
      }
    }
  }

  # A task runs a couple of sync gunicorn workers, so one busy client can take
  # them all. Follows waf_monitor_mode, so a new limit can be watched first.
  rule {
    name     = "site-rate-limit"
    priority = 6

    action {
      dynamic "block" {
        for_each = var.waf_monitor_mode ? [] : [1]
        content {
          custom_response {
            response_code = 429
          }
        }
      }

      dynamic "count" {
        for_each = var.waf_monitor_mode ? [1] : []
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit                 = var.site_rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300

        scope_down_statement {
          not_statement {
            statement {
              regex_match_statement {
                regex_string = local.waf_site_limit_exempt_regex

                field_to_match {
                  uri_path {}
                }

                # Case-sensitive on purpose: see waf_site_limit_exempt_regex.
                # Not URL-decoded either: CloudFront routes /%73tatic/ to the
                # app uncached, so it must stay under this limit.
                text_transformation {
                  priority = 0
                  type     = "NONE"
                }
              }
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "cloudfront-siteRateLimit"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "form-rate-limit"
    priority = 7

    action {
      dynamic "block" {
        for_each = var.waf_monitor_mode ? [] : [1]
        content {
          custom_response {
            response_code = 429
          }
        }
      }

      dynamic "count" {
        for_each = var.waf_monitor_mode ? [1] : []
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit                 = var.form_rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300

        scope_down_statement {
          regex_match_statement {
            regex_string = local.waf_form_paths_regex

            field_to_match {
              uri_path {}
            }

            text_transformation {
              priority = 0
              type     = "URL_DECODE"
            }

            text_transformation {
              priority = 1
              type     = "LOWERCASE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "cloudfront-formRateLimit"
      sampled_requests_enabled   = true
    }
  }

  # /static/ is cached and exempt from site-rate-limit, but each new path
  # misses the cache and reaches Django, so this is a looser backstop.
  rule {
    name     = "static-rate-limit"
    priority = 8

    action {
      dynamic "block" {
        for_each = var.waf_monitor_mode ? [] : [1]
        content {
          custom_response {
            response_code = 429
          }
        }
      }

      dynamic "count" {
        for_each = var.waf_monitor_mode ? [1] : []
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit                 = var.static_rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300

        scope_down_statement {
          byte_match_statement {
            search_string         = "/static/"
            positional_constraint = "STARTS_WITH"

            field_to_match {
              uri_path {}
            }

            # Case-sensitive, like the /static/* behaviour: /STATIC/ is under
            # site-rate-limit instead.
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "cloudfront-staticRateLimit"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = local.waf_managed_rule_groups

    content {
      name     = rule.value.name
      priority = rule.value.priority

      override_action {
        dynamic "count" {
          for_each = var.waf_monitor_mode ? [1] : []
          content {}
        }

        dynamic "none" {
          for_each = var.waf_monitor_mode ? [] : [1]
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          name        = rule.value.name
          vendor_name = rule.value.vendor_name

          dynamic "rule_action_override" {
            for_each = rule.value.count_rules

            content {
              name = rule_action_override.value

              action_to_use {
                count {}
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "cloudfront-${rule.value.metric_name}"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "cloudfrontWebAcl"
    sampled_requests_enabled   = true
  }

  tags = {
    Name = local.cloudfront_waf_name
  }
}

# Only blocked and counted requests are kept, with cookies, credentials and
# query strings (search terms) redacted.
resource "aws_cloudwatch_log_group" "waf" {
  count    = local.enable_cloudfront_waf ? 1 : 0
  provider = aws.us-east-1

  region = "us-east-1"

  name              = local.waf_log_group_name
  retention_in_days = local.cloudfront_log_retention_days
  tags = {
    Name = local.waf_log_group_name
  }
}

data "aws_iam_policy_document" "waf_logs" {
  count = local.enable_cloudfront_waf ? 1 : 0

  statement {
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.waf[0].arn}:*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "waf" {
  count    = local.enable_cloudfront_waf ? 1 : 0
  provider = aws.us-east-1

  region = "us-east-1"

  policy_name     = "${local.task_name}-waf-logs"
  policy_document = data.aws_iam_policy_document.waf_logs[0].json
}

resource "aws_wafv2_web_acl_logging_configuration" "cloudfront" {
  count    = local.enable_cloudfront_waf ? 1 : 0
  provider = aws.us-east-1

  resource_arn            = aws_wafv2_web_acl.cloudfront[0].arn
  log_destination_configs = [aws_cloudwatch_log_group.waf[0].arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }

  redacted_fields {
    single_header {
      name = "cookie"
    }
  }

  redacted_fields {
    query_string {}
  }

  logging_filter {
    default_behavior = "DROP"

    filter {
      behavior    = "KEEP"
      requirement = "MEETS_ANY"

      dynamic "condition" {
        for_each = ["BLOCK", "COUNT", "EXCLUDED_AS_COUNT"]

        content {
          action_condition {
            action = condition.value
          }
        }
      }
    }
  }

  depends_on = [aws_cloudwatch_log_resource_policy.waf]
}
