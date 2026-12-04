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
