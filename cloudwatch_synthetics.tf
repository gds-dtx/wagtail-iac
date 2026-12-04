# CloudWatch Synthetics canary that loads the front page every 5 minutes. The
# synthetic_canary alarm in cloudwatch_alarms.tf fires when its runs fail.

locals {
  canary_name        = lower(replace("${local.task_name}-frontpage", "/[^A-Za-z0-9_-]/", "-"))
  canary_bucket_name = "${local.task_name}-canary-${var.environment_name}"
  # Supported runtimes: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Library_nodejs_puppeteer.html
  canary_runtime_version = "syn-nodejs-puppeteer-19.0"
  # How long run artifacts (screenshots, HAR files, logs) are kept in S3 and in the console.
  canary_retention_days = 31
}

data "archive_file" "canary" {
  count = local.enable_monitoring_resources ? 1 : 0

  type        = "zip"
  source_file = "${path.module}/canary/index.js"
  # The canary only redeploys its code when zip_file changes, so the path carries the script's hash.
  output_path = "${path.root}/.terraform/tmp/${local.canary_name}-${filesha256("${path.module}/canary/index.js")}.zip"
}

resource "aws_synthetics_canary" "frontpage" {
  count = local.enable_monitoring_resources ? 1 : 0

  name                 = local.canary_name
  artifact_s3_location = "s3://${aws_s3_bucket.canary_artifacts[0].bucket}/"
  execution_role_arn   = aws_iam_role.canary[0].arn
  runtime_version      = local.canary_runtime_version
  handler              = "index.handler"
  zip_file             = data.archive_file.canary[0].output_path
  start_canary         = true
  # Remove the canary's Lambda function and layers when the canary is destroyed.
  delete_lambda = true

  success_retention_period = local.canary_retention_days
  failure_retention_period = local.canary_retention_days

  schedule {
    expression = "rate(5 minutes)"
  }

  run_config {
    timeout_in_seconds = 60
    environment_variables = {
      CANARY_URL = "https://${var.wagtail_domain}/"
    }
  }

  artifact_config {
    s3_encryption {
      encryption_mode = "SSE_S3"
    }
  }

  # The role's policy must exist before the first run, or the run cannot write artifacts.
  depends_on = [aws_iam_role_policy.canary]
}

## Artifacts bucket

resource "aws_s3_bucket" "canary_artifacts" {
  count = local.enable_monitoring_resources ? 1 : 0

  bucket = local.canary_bucket_name
  # Run artifacts are disposable, so turning monitoring off can remove a non-empty bucket.
  force_destroy = true

  tags = {
    Name = "${local.task_name}-canary"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "canary_artifacts" {
  count  = local.enable_monitoring_resources ? 1 : 0
  bucket = aws_s3_bucket.canary_artifacts[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_ownership_controls" "canary_artifacts" {
  count  = local.enable_monitoring_resources ? 1 : 0
  bucket = aws_s3_bucket.canary_artifacts[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "canary_artifacts" {
  count  = local.enable_monitoring_resources ? 1 : 0
  bucket = aws_s3_bucket.canary_artifacts[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Synthetics' retention periods do not delete the artifacts in S3.
resource "aws_s3_bucket_lifecycle_configuration" "canary_artifacts" {
  count  = local.enable_monitoring_resources ? 1 : 0
  bucket = aws_s3_bucket.canary_artifacts[0].id

  rule {
    id     = "expire-canary-artifacts"
    status = "Enabled"

    filter {}

    expiration {
      days = local.canary_retention_days
    }
  }
}

data "aws_iam_policy_document" "canary_artifacts_bucket" {
  count = local.enable_monitoring_resources ? 1 : 0

  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.canary_artifacts[0].arn,
      "${aws_s3_bucket.canary_artifacts[0].arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "canary_artifacts" {
  count  = local.enable_monitoring_resources ? 1 : 0
  bucket = aws_s3_bucket.canary_artifacts[0].id
  policy = data.aws_iam_policy_document.canary_artifacts_bucket[0].json

  depends_on = [aws_s3_bucket_public_access_block.canary_artifacts]
}

## Execution role

data "aws_iam_policy_document" "canary_assume" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "canary" {
  count = local.enable_monitoring_resources ? 1 : 0

  name               = "${local.task_name}-canary-role"
  assume_role_policy = data.aws_iam_policy_document.canary_assume.json
}

# Permissions from https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries_CanaryPermissions.html
data "aws_iam_policy_document" "canary" {
  count = local.enable_monitoring_resources ? 1 : 0

  statement {
    sid       = "WriteArtifacts"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.canary_artifacts[0].arn}/*"]
  }

  statement {
    sid       = "LocateArtifactsBucket"
    actions   = ["s3:GetBucketLocation"]
    resources = [aws_s3_bucket.canary_artifacts[0].arn]
  }

  statement {
    sid       = "ListBuckets"
    actions   = ["s3:ListAllMyBuckets"]
    resources = ["*"]
  }

  statement {
    sid = "WriteLogs"
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    # The canary's Lambda function is named cwsyn-<canary name>-<id>.
    resources = ["arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/cwsyn-${local.canary_name}-*"]
  }

  statement {
    sid       = "PublishMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["CloudWatchSynthetics"]
    }
  }
}

resource "aws_iam_role_policy" "canary" {
  count = local.enable_monitoring_resources ? 1 : 0

  name   = "${local.task_name}-canary-policy"
  role   = aws_iam_role.canary[0].id
  policy = data.aws_iam_policy_document.canary[0].json
}
