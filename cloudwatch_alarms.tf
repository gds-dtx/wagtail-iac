resource "aws_sns_topic" "alarm_notifications" {
  count = var.enable_monitoring ? 1 : 0

  name = format("wagtail-alarms-%s", var.wagtail_instance_id)
}

moved {
  from = aws_sns_topic.alarm_notifications
  to   = aws_sns_topic.alarm_notifications[0]
}

resource "aws_sns_topic_subscription" "alarm_email" {
  count = var.enable_monitoring && var.alarm_email != "" ? 1 : 0

  topic_arn = aws_sns_topic.alarm_notifications[0].arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# Posts alarms to Slack through Amazon Q Developer in chat applications,
# which subscribes itself to the topic.
resource "aws_chatbot_slack_channel_configuration" "alarms" {
  count = var.enable_monitoring && var.alarm_slack_channel_id != "" ? 1 : 0

  configuration_name = format("wagtail-alarms-%s", var.wagtail_instance_id)
  slack_team_id      = var.alarm_slack_workspace_id
  slack_channel_id   = var.alarm_slack_channel_id
  sns_topic_arns     = [aws_sns_topic.alarm_notifications[0].arn]
  iam_role_arn       = aws_iam_role.alarm_slack[0].arn
  logging_level      = "ERROR"

  # Caps what anyone in the channel can do through the app, whatever the role allows.
  guardrail_policy_arns       = [aws_iam_policy.alarm_slack[0].arn]
  user_authorization_required = true

  lifecycle {
    precondition {
      condition     = var.alarm_slack_workspace_id != ""
      error_message = "alarm_slack_workspace_id must be set when alarm_slack_channel_id is."
    }
  }
}

# Alarm notifications and their metric graphs only.
data "aws_iam_policy_document" "alarm_slack" {
  statement {
    effect = "Allow"
    actions = [
      "cloudwatch:Describe*",
      "cloudwatch:Get*",
      "cloudwatch:List*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "alarm_slack" {
  count = var.enable_monitoring && var.alarm_slack_channel_id != "" ? 1 : 0

  name   = "${local.task_name}-alarm-slack-policy"
  policy = data.aws_iam_policy_document.alarm_slack.json
}

data "aws_iam_policy_document" "alarm_slack_assume" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["chatbot.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "alarm_slack" {
  count = var.enable_monitoring && var.alarm_slack_channel_id != "" ? 1 : 0

  name               = "${local.task_name}-alarm-slack-role"
  assume_role_policy = data.aws_iam_policy_document.alarm_slack_assume.json
}

# Lets the Slack messages include the alarm's metric graph.
resource "aws_iam_role_policy_attachment" "alarm_slack" {
  count = var.enable_monitoring && var.alarm_slack_channel_id != "" ? 1 : 0

  role       = aws_iam_role.alarm_slack[0].name
  policy_arn = aws_iam_policy.alarm_slack[0].arn
}

resource "aws_cloudwatch_metric_alarm" "target_response_time" {
  count = local.enable_monitoring_resources ? 1 : 0

  alarm_name        = format("Target Response Time (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors ALB Target Group response time"

  namespace   = "AWS/ApplicationELB"
  metric_name = "TargetResponseTime"
  dimensions = {
    TargetGroup  = aws_lb_target_group.alb_tg.arn_suffix
    LoadBalancer = data.aws_lb.alb.arn_suffix
  }

  statistic           = "Average"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 1
  period              = 300

  datapoints_to_alarm = 7
  evaluation_periods  = 8

  alarm_actions = [
    aws_sns_topic.alarm_notifications[0].arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "live_task_count" {
  count = local.enable_monitoring_resources ? 1 : 0

  alarm_name        = format("Live Task Count (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the number of ECS Service tasks"

  namespace   = "AWS/ECS"
  metric_name = "LiveTaskCount"
  dimensions = {
    ClusterName = data.aws_ecs_cluster.ecs_cluster.cluster_name
    ServiceName = aws_ecs_service.ecs_service[0].name
  }

  statistic           = "Average"
  comparison_operator = "LessThanOrEqualToThreshold"
  threshold           = 0
  period              = 60

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  alarm_actions = [
    aws_sns_topic.alarm_notifications[0].arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "cpu_utilisation" {
  count = local.enable_monitoring_resources ? 1 : 0

  alarm_name        = format("CPU Utilisation (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the CPU utilisation of ECS Service"

  namespace   = "AWS/ECS"
  metric_name = "CPUUtilization"
  dimensions = {
    ClusterName = data.aws_ecs_cluster.ecs_cluster.cluster_name
    ServiceName = aws_ecs_service.ecs_service[0].name
  }

  statistic           = "Average"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  period              = 60

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  alarm_actions = [
    aws_sns_topic.alarm_notifications[0].arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "memory_utilisation" {
  count = local.enable_monitoring_resources ? 1 : 0

  alarm_name        = format("Memory Utilisation (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the Memory utilisation of ECS Service"

  namespace   = "AWS/ECS"
  metric_name = "MemoryUtilization"
  dimensions = {
    ClusterName = data.aws_ecs_cluster.ecs_cluster.cluster_name
    ServiceName = aws_ecs_service.ecs_service[0].name
  }

  statistic           = "Average"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  period              = 60

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  alarm_actions = [
    aws_sns_topic.alarm_notifications[0].arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "synthetic_canary" {
  count = local.enable_monitoring_resources ? 1 : 0

  alarm_name        = format("Synthetic Canary (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the success percentage of the front page Synthetics canary"

  namespace   = "CloudWatchSynthetics"
  metric_name = "SuccessPercent"
  dimensions = {
    CanaryName = aws_synthetics_canary.frontpage[0].name
  }

  statistic           = "Average"
  comparison_operator = "LessThanThreshold"
  threshold           = 90
  period              = 900

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  # No data means the canary has stopped running, which is treated as a failure.
  treat_missing_data = "breaching"

  alarm_actions = [
    aws_sns_topic.alarm_notifications[0].arn,
  ]
}
