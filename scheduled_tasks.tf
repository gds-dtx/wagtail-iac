data "aws_iam_policy_document" "ecs_events_assume" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

locals {
  enable_scheduled_tasks = var.bootstrap_step >= 2 && (var.enable_sync_external_content || var.enable_sync_content_catalogue || local.enable_ai)
  scheduled_task_definition_arns = concat(
    var.bootstrap_step >= 2 && (var.enable_sync_external_content || var.enable_sync_content_catalogue) ? [aws_ecs_task_definition.ecs_task_definition[0].arn] : [],
    local.enable_ai ? [aws_ecs_task_definition.ai[0].arn] : [],
  )
}

resource "aws_iam_role" "ecs_events" {
  count = local.enable_scheduled_tasks ? 1 : 0

  name               = "${local.task_name}-events-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_events_assume.json
}

resource "aws_iam_role_policy" "ecs_events_run_task" {
  count = local.enable_scheduled_tasks ? 1 : 0

  name = "${local.task_name}-events-run-task"
  role = aws_iam_role.ecs_events[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["ecs:RunTask"]
        # A list even for one ARN: policies compare semantically, so existing instances see no diff.
        Resource = local.scheduled_task_definition_arns
        Condition = {
          ArnLike = {
            "ecs:cluster" = data.aws_ecs_cluster.ecs_cluster.arn
          }
        }
      },
      {
        Effect = "Allow"
        Action = ["iam:PassRole"]
        Resource = [
          aws_iam_role.ecs_task_execution.arn,
          aws_iam_role.ecs_task_role.arn
        ]
      }
    ]
  })
}

resource "aws_cloudwatch_event_rule" "sync_external_content" {
  count = var.bootstrap_step >= 2 && var.enable_sync_external_content ? 1 : 0

  name                = "${local.task_name}-sync-external-content"
  description         = "Run sync_external_content management command"
  schedule_expression = var.sync_external_content_schedule
}

resource "aws_cloudwatch_event_target" "sync_external_content" {
  count = var.bootstrap_step >= 2 && var.enable_sync_external_content ? 1 : 0

  rule     = aws_cloudwatch_event_rule.sync_external_content[0].name
  arn      = data.aws_ecs_cluster.ecs_cluster.arn
  role_arn = aws_iam_role.ecs_events[0].arn

  ecs_target {
    launch_type         = "FARGATE"
    task_count          = 1
    task_definition_arn = aws_ecs_task_definition.ecs_task_definition[0].arn

    network_configuration {
      subnets          = data.aws_subnets.private_subnets.ids
      security_groups  = [aws_security_group.ecs_service.id]
      assign_public_ip = false
    }
  }

  input = jsonencode({
    containerOverrides = [
      {
        name    = local.task_name
        command = ["python", "manage.py", "sync_external_content"]
      }
    ]
  })
}

resource "aws_cloudwatch_event_rule" "sync_content_catalogue" {
  count = var.bootstrap_step >= 2 && var.enable_sync_content_catalogue ? 1 : 0

  name                = "${local.task_name}-sync-content-catalogue"
  description         = "Run sync_content_catalogue management command"
  schedule_expression = var.sync_content_catalogue_schedule
}

resource "aws_cloudwatch_event_target" "sync_content_catalogue" {
  count = var.bootstrap_step >= 2 && var.enable_sync_content_catalogue ? 1 : 0

  rule     = aws_cloudwatch_event_rule.sync_content_catalogue[0].name
  arn      = data.aws_ecs_cluster.ecs_cluster.arn
  role_arn = aws_iam_role.ecs_events[0].arn

  ecs_target {
    launch_type         = "FARGATE"
    task_count          = 1
    task_definition_arn = aws_ecs_task_definition.ecs_task_definition[0].arn

    network_configuration {
      subnets          = data.aws_subnets.private_subnets.ids
      security_groups  = [aws_security_group.ecs_service.id]
      assign_public_ip = false
    }
  }

  input = jsonencode({
    containerOverrides = [
      {
        name    = local.task_name
        command = ["python", "manage.py", "sync_content_catalogue"]
      }
    ]
  })
}
