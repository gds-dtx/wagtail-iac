resource "aws_sns_topic" "alarm_notifications" {
  name = format("wagtail-alarms-%s", var.wagtail_instance_id)
}

resource "aws_cloudwatch_metric_alarm" "target_response_time" {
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
    aws_sns_topic.alarm_notifications.arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "live_task_count" {
  alarm_name        = format("Live Task Count (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the number of ECS Service tasks"

  namespace   = "AWS/ECS"
  metric_name = "LiveTaskCount"
  dimensions = {
    ClusterName = data.aws_ecs_cluster.ecs_cluster.cluster_name
    ServiceName = try(aws_ecs_service.ecs_service[0].name, null)
  }

  statistic           = "Average"
  comparison_operator = "LessThanOrEqualToThreshold"
  threshold           = 0
  period              = 60

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  alarm_actions = [
    aws_sns_topic.alarm_notifications.arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "cpu_utilisation" {
  alarm_name        = format("CPU Utilisation (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the CPU utilisation of ECS Service"

  namespace   = "AWS/ECS"
  metric_name = "CPUUtilization"
  dimensions = {
    ClusterName = data.aws_ecs_cluster.ecs_cluster.cluster_name
    ServiceName = try(aws_ecs_service.ecs_service[0].name, null)
  }

  statistic           = "Average"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  period              = 60

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  alarm_actions = [
    aws_sns_topic.alarm_notifications.arn,
  ]
}

resource "aws_cloudwatch_metric_alarm" "memory_utilisation" {
  alarm_name        = format("Memory Utilisation (%s)", var.wagtail_instance_id)
  alarm_description = "Monitors the Memory utilisation of ECS Service"

  namespace   = "AWS/ECS"
  metric_name = "MemoryUtilization"
  dimensions = {
    ClusterName = data.aws_ecs_cluster.ecs_cluster.cluster_name
    ServiceName = try(aws_ecs_service.ecs_service[0].name, null)
  }

  statistic           = "Average"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  period              = 60

  datapoints_to_alarm = 1
  evaluation_periods  = 1

  alarm_actions = [
    aws_sns_topic.alarm_notifications.arn,
  ]
}
