resource "aws_cloudwatch_dashboard" "service" {
  count = local.enable_monitoring_resources ? 1 : 0

  dashboard_name = format("%s-service", var.wagtail_instance_id)

  dashboard_body = jsonencode({
    widgets = flatten([
      module.requests.json,
      # CloudWatch rejects an alarm widget with no alarms.
      length(local.dashboard_alarm_arns) > 0 ? [module.alarms.json] : [],
      module.resource_utilisation.json,
      module.target_response_time.json,
      module.task_health.json,
      module.memory_utilisation.json,
      module.cpu_utilisation.json,
      module.response_statuses.json,
      module.error_logs.json,
      module.database_capacity.json,
      module.database_cpu.json,
      module.database_latency.json,
      module.database_health.json,
    ])
  })
}

moved {
  from = aws_cloudwatch_dashboard.service
  to   = aws_cloudwatch_dashboard.service[0]
}

resource "aws_cloudwatch_dashboard" "traffic" {
  count = local.enable_monitoring_resources && local.enable_cloudfront_access_log_delivery ? 1 : 0

  dashboard_name = format("%s-traffic", var.wagtail_instance_id)

  dashboard_body = jsonencode({
    widgets = [
      module.text_title.json,
      module.total_page_views.json,
      module.unique_visitors.json,
      module.page_views.json,
      module.text_most_visited.json,
      module.top_10_page_views.json,
      module.top_10_roles.json,
      module.text_audience.json,
      module.how_people_arrive.json,
      module.device_breakdown.json,
      module.text_referrers_and_links.json,
      module.external_referrers.json,
      module.broken_internal_links.json,
      module.broken_external_links.json,
      module.text_other.json,
      module.downloads.json,
      module.countries.json,
    ]
  })
}

module "text_title" {
  source = "./widget"

  type = "text"

  width  = 24
  height = 3

  x = 0
  y = 0

  properties = {
    markdown = "# Capability Framework: Traffic Analytics\nSource: **CloudFront edge access logs** (us-east-1) over the selected time range. Page views exclude static assets, documents, downloads, admin, search, API, etc. Bots and our own monitoring are excluded everywhere except *Device breakdown* (only those who kindly identify). Counts include cached hits. Visitor figures are approximate (e.g. distinct IP, **not** unique people)."
  }
}

module "text_most_visited" {
  source = "./widget"

  type = "text"

  width  = 24
  height = 1

  x = 0
  y = 8

  properties = {
    markdown = "## Most-visited content"
  }
}

module "text_audience" {
  source = "./widget"

  type = "text"

  width  = 24
  height = 1

  x = 0
  y = 18

  properties = {
    markdown = "## Audience"
  }
}

module "text_referrers_and_links" {
  source = "./widget"

  type = "text"

  width  = 24
  height = 1

  x = 0
  y = 27

  properties = {
    markdown = "## Referrers & broken links"
  }
}

module "text_other" {
  source = "./widget"

  type = "text"

  width  = 24
  height = 1

  x = 0
  y = 35

  properties = {
    markdown = "## Other"
  }
}

module "alarms" {
  source = "./widget"

  type = "alarm"

  width  = 6
  height = 6

  x = 0
  y = 0

  properties = {
    title  = "Alarms List"
    alarms = local.dashboard_alarm_arns
  }
}

locals {
  # compact() drops alarms that do not exist, so the widget never lists a null.
  dashboard_alarm_arns = compact([
    try(aws_cloudwatch_metric_alarm.target_response_time[0].arn, ""),
    try(aws_cloudwatch_metric_alarm.live_task_count[0].arn, ""),
    try(aws_cloudwatch_metric_alarm.cpu_utilisation[0].arn, ""),
    try(aws_cloudwatch_metric_alarm.memory_utilisation[0].arn, ""),
    try(aws_cloudwatch_metric_alarm.synthetic_canary[0].arn, ""),
  ])
}

module "broken_external_links" {
  source = "./widget"

  type = "log"

  width  = 8
  height = 7

  x = 16
  y = 28

  properties = {
    title   = "Broken external links"
    region  = "us-east-1"
    stacked = false
    view    = "table"

    query = format(
      "SOURCE \"%v\" |\nfilter `sc-status` = \"404\"\n| filter `cs(Referer)` like /^https?:\\/\\//\n| filter `cs(Referer)` not like /^https?:\\/\\/%s/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| filter `cs-uri-stem` not like /^\\/\\./\n| filter `cs-uri-stem` not like /\\.(php|yml|yaml|env|sql|bak|conf|ini|git)$/\n| parse `cs(Referer)` /^https?:\\/\\/(?<LinkingSite>[^\\/:?#]+)/\n| fields `cs-uri-stem` as `Linked page`\n| stats count(*) as Hits, values(LinkingSite) as `Linking sites` by `Linked page`\n| sort Hits desc\n| limit 50",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
      local.wagtail_escaped_domain,
    )
  }
}

module "broken_internal_links" {
  source = "./widget"

  type = "log"

  width  = 8
  height = 7

  x = 8
  y = 28

  properties = {
    title   = "Broken internal links"
    region  = "us-east-1"
    stacked = false
    view    = "table"
    query = format(
      "SOURCE \"%v\" |\nfilter `sc-status` = \"404\"\n| filter `cs(Referer)` like /^https?:\\/\\/%s/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|api|admin|search|accounts|django-admin|service|wfo|module|cgi-bin|fuel|server-common|bludit)\\//\n| fields `cs-uri-stem` as Page\n| stats count(*) as Hits, values(`cs(Referer)`) as Referrers by Page\n| sort Hits desc\n| limit 50",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
      local.wagtail_escaped_domain,
    )
  }
}

module "countries" {
  source = "./widget"

  type = "log"

  width  = 10
  height = 7

  x = 14
  y = 36

  properties = {
    title   = "Countries"
    view    = "pie"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| stats count(*) as Views by `c-country` as Country\n| sort Views desc\n| limit 10",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "cpu_utilisation" {
  source = "./widget"

  type = "metric"

  width  = 5
  height = 5

  x = 19
  y = 12

  properties = {
    title                    = "CPU Utilisation"
    view                     = "gauge"
    region                   = "eu-west-2"
    period                   = 60
    liveData                 = true
    singleValueFullPrecision = false
    stat                     = "Average"

    metrics = [
      [
        "AWS/ECS",
        "CPUUtilization",
        "ServiceName",
        try(aws_ecs_service.ecs_service[0].name, null),
        "ClusterName",
        data.aws_ecs_cluster.ecs_cluster.cluster_name,
        {
          region = "eu-west-2"
        }
      ]
    ]

    yAxis = {
      left = {
        min = 0,
        max = 100
      }
    }

    annotations = {
      horizontal = [
        {
          color = "#b2df8d"
          label = "Ok"
          value = 70
          fill  = "below"
        },
        [
          {
            color = "#f89256"
            label = "Caution"
            value = 70
          },
          {
            value = 80
            label = "Caution"
          }
        ],
        {
          color = "#d62728"
          label = "Alert"
          value = 80
          fill  = "above"
        }
      ]
    }


    legend = {
      position = "hidden"
    }
  }
}

module "database_capacity" {
  source = "./widget"

  type = "metric"

  width  = 12
  height = 6

  x = 0
  y = 22

  properties = {
    title    = "Database capacity (ACU)"
    region   = "eu-west-2"
    view     = "timeSeries"
    stacked  = false
    period   = 60
    stat     = "Average"
    liveData = true

    metrics = [
      [
        "AWS/RDS",
        "ServerlessDatabaseCapacity",
        "Role",
        "WRITER",
        "DBClusterIdentifier",
        aws_rds_cluster.db.cluster_identifier,
        {
          region = "eu-west-2"
          label  = "Writer"
        }
      ],
      [
        "...",
        "READER",
        ".",
        ".",
        {
          region = "eu-west-2"
          label  = "Reader"
          color  = "#c7c7c7"
        }
      ]
    ]

    yAxis = {
      left = {
        min = 0
      }
    }

    annotations = {
      horizontal = [
        {
          label = "Max capacity"
          value = 32
          fill  = "above"
        }
      ]
    }
  }
}

module "database_cpu" {
  source = "./widget"

  type = "metric"

  width  = 12
  height = 6

  x = 12
  y = 22

  properties = {
    title    = "Database CPU and connections (writer)"
    region   = "eu-west-2"
    view     = "timeSeries"
    stacked  = false
    period   = 60
    liveData = true
    stat     = "Maximum"

    metrics = [
      [
        "AWS/RDS",
        "CPUUtilization",
        "Role",
        "WRITER",
        "DBClusterIdentifier",
        aws_rds_cluster.db.cluster_identifier,
        {
          stat  = "Average"
          label = "CPU %"
        }
      ],
      [
        ".",
        "DatabaseConnections",
        ".",
        ".",
        ".",
        ".",
        {
          label = "Connections"
          yAxis = "right"
        }
      ]
    ]

    yAxis = {
      left = {
        min   = 0
        max   = 100
        label = "%"
      }

      right = {
        min = 0
      }
    }
  }
}

module "database_health" {
  source = "./widget"

  type = "metric"

  width  = 12
  height = 6

  x = 12
  y = 28

  properties = {
    title    = "Database health (writer)"
    region   = "eu-west-2"
    view     = "timeSeries"
    stacked  = false
    period   = 300
    liveData = true
    stat     = "Sum"

    metrics = [
      [
        "AWS/RDS",
        "BufferCacheHitRatio",
        "Role",
        "WRITER",
        "DBClusterIdentifier",
        aws_rds_cluster.db.cluster_identifier,
        {
          stat  = "Average"
          label = "Buffer cache hit %"
        }
      ],
      [
        ".",
        "Deadlocks",
        ".",
        ".",
        ".",
        ".",
        {
          label = "Deadlocks"
          color = "#d62728"
          yAxis = "right"
        }
      ]
    ],

    yAxis = {
      left = {
        min = 0
        max = 100
      }

      right = {
        min = 0
      }
    }
  }
}

module "database_latency" {
  source = "./widget"

  type = "metric"

  width  = 12
  height = 6

  x = 0
  y = 28

  properties = {
    title    = "Database latency (writer)"
    region   = "eu-west-2"
    view     = "timeSeries"
    stacked  = false
    period   = 60
    stat     = "Average"
    liveData = true

    metrics = [
      [{
        expression = "r * 1000"
        label      = "Read (ms)"
        id         = "read_ms"
      }],
      [{
        expression = "w * 1000"
        label      = "Write (ms)"
        id         = "write_ms"
      }],
      [
        "AWS/RDS",
        "ReadLatency",
        "Role",
        "WRITER",
        "DBClusterIdentifier",
        aws_rds_cluster.db.cluster_identifier,
        {
          id      = "r",
          visible = false
        }
      ],
      [
        ".",
        "WriteLatency",
        ".",
        ".",
        ".",
        ".",
        {
          id      = "w"
          visible = false
      }],
      [
        ".",
        "CommitLatency",
        ".",
        ".",
        ".",
        ".",
        {
          label = "Commit (ms)"
      }],
    ]

    yAxis = {
      left = {
        min   = 0
        label = "ms"
      }
    }
  }
}

module "device_breakdown" {
  source = "./widget"

  type = "log"

  width  = 12
  height = 8

  x = 12
  y = 19

  properties = {
    title   = "Device breakdown (incl. bots)"
    region  = "us-east-1"
    stacked = false
    view    = "pie"
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| fields (`cs(User-Agent)` like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/) as is_bot,\n         (`cs(User-Agent)` like /Mobile/) as is_mobile\n| fields ((1 - is_bot) * (2 - is_mobile)) as cat\n| fields trim(substr(\"Bots      Mobile    Desktop   \", cat * 10, 10)) as Device\n| stats count(*) as Views by Device",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "downloads" {
  source = "./widget"

  type = "log"

  width  = 14
  height = 7

  x = 0
  y = 36

  properties = {
    title   = "Downloads"
    view    = "bar"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` in [\"/download/roles.csv\", \"/download/skills.csv\", \"/download/changelog.csv\"]\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| fields (`cs-uri-stem` = \"/download/roles.csv\") as is_roles,\n\n         (`cs-uri-stem` = \"/download/skills.csv\") as is_skills,\n\n         (`cs-uri-stem` = \"/download/changelog.csv\") as is_changelog\n\n| stats sum(is_roles) as Roles, sum(is_skills) as Skills, sum(is_changelog) as Changelog by bin(24h)",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "error_logs" {
  source = "./widget"

  type = "log"

  width  = 14
  height = 5

  x = 0
  y = 17

  properties = {
    title   = "Latest Error Logs"
    view    = "table"
    region  = "eu-west-2"
    stacked = false
    query = format(
      "SOURCE \"%s\" |\nfields @timestamp, event\n| filter level = \"error\"\n| sort @timestamp desc\n| limit 50",
      aws_cloudwatch_log_group.wagtail.name,
    )
  }
}

module "external_referrers" {
  source = "./widget"

  type = "log"

  width  = 8
  height = 7

  x = 0
  y = 28

  properties = {
    title   = "Top external referrers (by site)"
    view    = "table"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| filter `cs(Referer)` like /^https?:\\/\\//\n| filter `cs(Referer)` not like /^https?:\\/\\/%s/\n| parse `cs(Referer)` /^https?:\\/\\/(?<Referrer>[^\\/:?#]+)/\n| stats count(*) as Arrivals by Referrer\n| sort Arrivals desc\n| limit 25",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
      local.wagtail_escaped_domain,
    )
  }
}

module "how_people_arrive" {
  source = "./widget"

  type = "log"

  width  = 12
  height = 8

  x = 0
  y = 19

  properties = {
    title   = "How people arrive (landing page views)"
    view    = "pie"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| filter `cs(Referer)` not like /^https?:\\/\\/%s/\n| fields (`cs(Referer)` like /^https?:\\/\\//) as has_ref,\n         (`cs(Referer)` like /(?i)^https?:\\/\\/([^\\/]+\\.)?(google|bing|duckduckgo|yahoo|ecosia|baidu|yandex)\\./) as from_search\n| fields (has_ref + from_search) as cat\n| fields trim(substr(\"Direct        Other website Search engine \", cat * 14, 14)) as Source\n| stats count(*) as Arrivals by Source",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
      local.wagtail_escaped_domain,
    )
  }
}

module "memory_utilisation" {
  source = "./widget"

  type = "metric"

  width  = 5
  height = 5

  x = 14
  y = 12

  properties = {
    title                    = "Memory Utilisation"
    period                   = 60
    liveData                 = true
    singleValueFullPrecision = false
    stat                     = "Average"
    view                     = "gauge"
    region                   = "eu-west-2"

    metrics = [
      [
        "AWS/ECS",
        "MemoryUtilization",
        "ServiceName",
        try(aws_ecs_service.ecs_service[0].name, null),
        "ClusterName",
        data.aws_ecs_cluster.ecs_cluster.cluster_name,
        {
          region = "eu-west-2"
        }
      ]
    ]

    yAxis = {
      left = {
        min = 0
        max = 100
      }
    }

    annotations = {
      horizontal = [
        {
          color = "#b2df8d"
          label = "Ok"
          value = 70
          fill  = "below"
        },
        [
          {
            color = "#f89256"
            label = "Caution"
            value = 70
          },
          {
            value = 80
            label = "Caution"
          }
        ],
        {
          color = "#d62728"
          label = "Alert"
          value = 80
          fill  = "above"
        }
      ]
    }

    legend = {
      position = "hidden"
    }
  }
}

module "page_views" {
  source = "./widget"

  type = "log"

  width  = 16
  height = 5

  x = 8
  y = 3

  properties = {
    title   = "Page views (per 5-min)"
    view    = "bar"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| stats count(*) as Views by bin(5m)",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "requests" {
  source = "./widget"

  type = "metric"

  width  = 18
  height = 6

  x = 6
  y = 0

  properties = {
    title    = "Requests (per min)"
    view     = "timeSeries"
    stacked  = false
    region   = "eu-west-2"
    period   = 60
    stat     = "Sum"
    liveData = true

    metrics = [
      [
        "AWS/CloudFront",
        "Requests",
        "Region",
        "Global",
        "DistributionId",
        try(aws_cloudfront_distribution.this[0].id, null),
        {
          region = "us-east-1"
          label  = "Total Requests"
        }
      ],
      [
        "AWS/ApplicationELB",
        "RequestCount",
        "LoadBalancer",
        data.aws_lb.alb.arn_suffix,
        {
          region = "eu-west-2"
          label  = "Requests served by ALB"
          color  = "#2ca02c"
        }
      ],
      [
        "AWS/ApplicationELB",
        "HTTPCode_Target_4XX_Count",
        "LoadBalancer",
        data.aws_lb.alb.arn_suffix,
        {
          region = "eu-west-2"
          label  = "4xx HTTP responces"
          color  = "#ff7f0e"
        }
      ],
      [
        "AWS/ApplicationELB",
        "HTTPCode_Target_5XX_Count",
        "LoadBalancer",
        data.aws_lb.alb.arn_suffix,
        {
          region = "eu-west-2"
          label  = "5xx HTTP responces"
        }
      ]
    ]
  }
}

module "resource_utilisation" {
  source = "./widget"

  type = "metric"

  width  = 10
  height = 5

  x = 14
  y = 17

  properties = {
    title    = "Resource Utilisation"
    view     = "timeSeries"
    stacked  = false
    region   = "eu-west-2"
    period   = 60
    liveData = true
    stat     = "Average"

    metrics = [
      [
        "AWS/ECS",
        "CPUUtilization",
        "ServiceName",
        try(aws_ecs_service.ecs_service[0].name, null),
        "ClusterName",
        data.aws_ecs_cluster.ecs_cluster.cluster_name,
        {
          region = "eu-west-2"
        }
      ],
      [
        ".",
        "MemoryUtilization",
        ".",
        ".",
        ".",
        ".",
        {
          region = "eu-west-2"
        }
      ]
    ]

    annotations = {
      horizontal = [
        {
          label = "Alarm Threshold"
          value = 80
          fill  = "above"
        }
      ]
    }
  }
}

module "response_statuses" {
  source = "./widget"

  type = "metric"

  width  = 18
  height = 6

  x = 6
  y = 6

  properties = {
    title                = "Response Statuses"
    view                 = "timeSeries"
    stacked              = true
    region               = "eu-west-2"
    stat                 = "Sum"
    period               = 300
    liveData             = true
    setPeriodToTimeRange = true

    metrics = [
      [
        {
          expression = "100*m2xx/(m2xx+m3xx+m4xx+m5xx)"
          label      = "2xx (Success)"
          id         = "e1"
          period     = 300
          color      = "#2ca02c"
          region     = "eu-west-2"
        }
      ],
      [
        {
          expression = "100*m3xx/(m2xx+m3xx+m4xx+m5xx)"
          label      = "3xx (Redirect)"
          id         = "e4"
          period     = 300
          color      = "#1f77b4"
          region     = "eu-west-2"
        }
      ],
      [
        {
          expression = "100*m4xx/(m2xx+m3xx+m4xx+m5xx)"
          label      = "4xx (Client Error)"
          id         = "e2"
          period     = 300
          color      = "#ff7f0e"
          region     = "eu-west-2"
        }
      ],
      [
        {
          expression = "100*m5xx/(m2xx+m3xx+m4xx+m5xx)"
          label      = "5xx (Server Error)"
          id         = "e3"
          period     = 300
          color      = "#d62728"
          region     = "eu-west-2"
        }
      ],
      [
        "AWS/ApplicationELB",
        "HTTPCode_Target_2XX_Count",
        "LoadBalancer",
        data.aws_lb.alb.arn_suffix,
        {
          label   = "2xx"
          id      = "m2xx"
          visible = false
          region  = "eu-west-2"
        }
      ],
      [
        ".",
        "HTTPCode_Target_5XX_Count",
        ".",
        ".",
        {
          label   = "5xx"
          id      = "m5xx"
          visible = false
          region  = "eu-west-2"
        }
      ],
      [
        ".",
        "HTTPCode_Target_3XX_Count",
        ".",
        ".",
        {
          label   = "3xx"
          id      = "m3xx"
          visible = false
          region  = "eu-west-2"
        }
      ],
      [
        ".",
        "HTTPCode_Target_4XX_Count",
        ".",
        ".",
        {
          label   = "4xx"
          id      = "m4xx"
          visible = false
          region  = "eu-west-2"
        }
      ]
    ]

    yAxis = {
      left = {
        min   = 0
        max   = 100
        label = "%"
      }
    }
  }
}

module "target_response_time" {
  source = "./widget"

  type = "metric"

  width  = 14
  height = 5

  x = 0
  y = 12

  properties = {
    title    = "Target Response Time"
    view     = "timeSeries"
    stacked  = false
    region   = "eu-west-2"
    period   = 300
    stat     = "p90"
    liveData = true

    metrics = [
      [
        "AWS/ApplicationELB",
        "TargetResponseTime",
        "LoadBalancer",
        data.aws_lb.alb.arn_suffix,
        {
          region = "eu-west-2"
          stat   = "p50"
          color  = "#c7c7c7"
          label  = "50th percentile"
        }
      ],
      [
        "...",
        {
          region = "eu-west-2"
          color  = "#c7c7c7"
          label  = "90th percentile"
        }
      ],
      [
        "...",
        {
          region = "eu-west-2"
          stat   = "p99"
          color  = "#c7c7c7"
          label  = "99th percentile"
        }
      ],
      [
        "...",
        {
          region = "eu-west-2"
          stat   = "Average"
          label  = "Average"
          color  = "#9467bd"
        }
      ]
    ]

    annotations = {
      horizontal = [
        {
          label = "Alarm Threshold (average only)"
          value = 1
          fill  = "above"
        }
      ]
    }

    legend = {
      position = "hidden"
    }
  }
}

module "task_health" {
  source = "./widget"

  type = "metric"

  width  = 6
  height = 6

  x = 0
  y = 6

  properties = {
    title    = "Task Health"
    view     = "timeSeries"
    region   = "eu-west-2"
    stacked  = false
    period   = 60
    liveData = true
    stat     = "Average"

    metrics = [
      [
        "ECS/ContainerInsights",
        "RunningTaskCount",
        "ServiceName",
        try(aws_ecs_service.ecs_service[0].name, null),
        "ClusterName",
        data.aws_ecs_cluster.ecs_cluster.cluster_name,
        {
          color  = "#1f77b4"
          label  = "Tasks (running)"
          region = "eu-west-2"
        }
      ],
      [
        "AWS/ApplicationELB",
        "HealthyHostCount",
        "TargetGroup",
        aws_lb_target_group.alb_tg.arn_suffix,
        "LoadBalancer",
        data.aws_lb.alb.arn_suffix,
        {
          region = "eu-west-2"
          label  = "Healthy Hosts"
          color  = "#98df8a"
        }
      ],
      [
        ".",
        "UnHealthyHostCount",
        ".",
        ".",
        ".",
        ".",
        {
          region = "eu-west-2"
          color  = "#d62728"
          label  = "Unhealthy Hosts"
        }
      ],
      [
        "ECS/ContainerInsights",
        "DesiredTaskCount",
        "ServiceName",
        try(aws_ecs_service.ecs_service[0].name, null),
        "ClusterName",
        data.aws_ecs_cluster.ecs_cluster.cluster_name,
        {
          color  = "#2ca02c"
          region = "eu-west-2"
          label  = "Desired Tasks"
        }
      ]
    ]

    annotations = {
      horizontal = [
        {
          label = "Alert Threshold"
          value = 0
          fill  = "below"
        }
      ]
    }

    legend = {
      position = "hidden"
    }
  }
}

module "top_10_page_views" {
  source = "./widget"

  type = "log"

  width  = 12
  height = 9

  x = 0
  y = 9

  properties = {
    title   = "Top 10 pages"
    view    = "pie"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| filter `cs-uri-stem` not like /^\\/role\\//\n| stats count(*) as views by `cs-uri-stem`\n| sort views desc\n| limit 10",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "top_10_roles" {
  source = "./widget"

  type = "log"

  width  = 12
  height = 9

  x = 12
  y = 9

  properties = {
    title   = "Top 10 roles"
    view    = "pie"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| filter `cs-uri-stem` like /^\\/role\\//\n| stats count(*) as views by `cs-uri-stem`\n| sort views desc\n| limit 10",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "total_page_views" {
  source = "./widget"

  type = "log"

  width  = 4
  height = 5

  x = 0
  y = 3

  properties = {
    title   = "Total page views"
    view    = "number"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| stats count(*) as `Page views`",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}

module "unique_visitors" {
  source = "./widget"

  type = "log"

  width  = 4
  height = 5

  x = 4
  y = 3

  properties = {
    title   = "Unique visitors (approx.)"
    view    = "number"
    region  = "us-east-1"
    stacked = false
    query = format(
      "SOURCE \"%v\" |\nfilter `cs-method` = \"GET\" and `sc-status` = \"200\"\n| filter `cs-uri-stem` like /\\/$/ and `cs-uri-stem` not like /^\\/(static|assets|gen|media|documents|download|api|admin|django-admin|accounts|_util|search|page-feedback)\\//\n| filter `cs-uri-query` not like /page_feedback=sent/\n| filter `cs(User-Agent)` not like /(?i)bot|crawl|spider|slurp|headless|CloudWatchSynthetics|python-requests|curl|wget/\n| stats count_distinct(`c-ip`) as `Unique visitors`",
      try(aws_cloudwatch_log_group.cloudfront_access[0].arn, null),
    )
  }
}
