data "aws_lb" "alb" {
  arn = var.alb_arn
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = data.aws_lb.alb.arn
  port              = var.port

  protocol        = var.bootstrap_step >= 3 ? "HTTPS" : "HTTP"
  ssl_policy      = var.bootstrap_step >= 3 ? "ELBSecurityPolicy-TLS13-1-2-2021-06" : null
  certificate_arn = var.bootstrap_step >= 3 ? aws_acm_certificate_validation.wagtail_cert[0].certificate_arn : null

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
      message_body = "Not found"
    }
  }
}

resource "aws_lb_listener_rule" "www_strip" {
  listener_arn = aws_lb_listener.http.arn

  priority = 1

  action {
    type = "redirect"

    redirect {
      host        = var.wagtail_domain
      port        = 443
      status_code = "HTTP_301"
    }
  }

  condition {
    host_header {
      values = [
        format("www.%s", var.wagtail_domain),
      ]
    }
  }

  condition {
    http_header {
      http_header_name = "X-ALB-Protection"
      values           = [random_password.cloudfront_origin_header.result]
    }
  }

  lifecycle {
    create_before_destroy = false
  }

  depends_on = [
    aws_lb_target_group.alb_tg
  ]
}

resource "aws_lb_listener_rule" "blocked_extensions" {
  listener_arn = aws_lb_listener.http.arn

  priority = 2

  action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
      message_body = "Not found"
    }
  }

  condition {
    path_pattern {
      regex_values = [
        "^.*/\\.(env|git)([./].*)?$",
        "^.*\\.php(/.*)?$",
        "^.*/wp-.*$",
      ]
    }
  }

  condition {
    http_header {
      http_header_name = "X-ALB-Protection"
      values           = [random_password.cloudfront_origin_header.result]
    }
  }

  lifecycle {
    create_before_destroy = false
  }

  depends_on = [
    aws_lb_target_group.alb_tg
  ]
}

resource "aws_lb_listener_rule" "well_known_security" {
  listener_arn = aws_lb_listener.http.arn

  priority = 3

  action {
    type = "redirect"

    redirect {
      host        = "vulnerability-reporting.service.security.gov.uk"
      path        = "/.well-known/security.txt"
      port        = 443
      protocol    = "HTTPS"
      status_code = "HTTP_302"
    }
  }

  condition {
    path_pattern {
      regex_values = [
        "^(/\\.well[-_]known)?/security\\.txt$",
      ]
    }
  }

  condition {
    http_header {
      http_header_name = "X-ALB-Protection"
      values           = [random_password.cloudfront_origin_header.result]
    }
  }

  lifecycle {
    create_before_destroy = false
  }

  depends_on = [
    aws_lb_target_group.alb_tg
  ]
}

resource "aws_lb_listener_rule" "well_known_hosting" {
  listener_arn = aws_lb_listener.http.arn

  priority = 4

  action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      status_code  = "200"
      message_body = "https://aws.amazon.com/cloudfront/\nhttps://github.com/gds-dtx/wagtail-iac"
    }
  }

  condition {
    path_pattern {
      regex_values = [
        "^/\\.well[-_]known\\/hosting(-provider)?$",
      ]
    }
  }

  condition {
    http_header {
      http_header_name = "X-ALB-Protection"
      values           = [random_password.cloudfront_origin_header.result]
    }
  }

  lifecycle {
    create_before_destroy = false
  }

  depends_on = [
    aws_lb_target_group.alb_tg
  ]
}

resource "aws_lb_listener_rule" "well_known_cf_status" {
  listener_arn = aws_lb_listener.http.arn

  priority = 5

  action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      status_code  = "200"
      message_body = "OK"
    }
  }

  condition {
    path_pattern {
      regex_values = [
        "^/\\.well[-_]known\\/cloudfront-status$",
      ]
    }
  }

  condition {
    http_header {
      http_header_name = "X-ALB-Protection"
      values           = [random_password.cloudfront_origin_header.result]
    }
  }

  lifecycle {
    create_before_destroy = false
  }

  depends_on = [
    aws_lb_target_group.alb_tg
  ]
}

resource "aws_lb_listener_rule" "alb_rule" {
  listener_arn = aws_lb_listener.http.arn

  priority = 200

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.alb_tg.arn
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  condition {
    host_header {
      values = [var.wagtail_domain]
    }
  }

  condition {
    http_header {
      http_header_name = "X-ALB-Protection"
      values           = [random_password.cloudfront_origin_header.result]
    }
  }

  lifecycle {
    create_before_destroy = false
  }

  depends_on = [
    aws_lb_target_group.alb_tg
  ]
}

resource "aws_lb_target_group" "alb_tg" {
  name        = "${local.task_name}-tg"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  # Ensure listener rule is removed before TG
  lifecycle {
    create_before_destroy = false
  }

  health_check {
    path                = "/api/health/"
    port                = "traffic-port" # use the port the container listens on
    protocol            = "HTTP"
    interval            = 30
    timeout             = 10
    healthy_threshold   = 3
    unhealthy_threshold = 3
    matcher             = "200-299" # adjust as needed
  }
}
