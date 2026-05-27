# =====================================================
# SNS Topic para alertas de billing
# =====================================================
resource "aws_sns_topic" "billing_alerts" {
  name = "${var.project_name}-billing-alerts"

  tags = merge(local.tags, {
    Name = "${var.project_name}-billing-sns"
  })
}

# Suscripción por email (reemplaza TU_EMAIL con tu email real)
resource "aws_sns_topic_subscription" "billing_email" {
  topic_arn = aws_sns_topic.billing_alerts.arn
  protocol  = "email"
  endpoint  = "TU_EMAIL@dominio.com"  # Reemplaza con tu email
}

# =====================================================
# AWS Budget - $100 USD anual
# =====================================================
resource "aws_budgets_budget" "minecraft_credits" {
  name         = "minecraft-total-credits-budget"
  budget_type  = "COST"
  limit_amount = "100.00"
  limit_unit   = "USD"
  time_unit    = "ANNUALLY"

  # Alerta al 50%
  notification {
    notification_type = "ACTUAL"
    comparison_operator = "GREATER_THAN"
    threshold          = 50
    threshold_type     = "PERCENTAGE"
    subscriber_email_addresses = ["TU_EMAIL@dominio.com"]  # Reemplaza con tu email
  }

  # Alerta al 80%
  notification {
    notification_type = "ACTUAL"
    comparison_operator = "GREATER_THAN"
    threshold          = 80
    threshold_type     = "PERCENTAGE"
    subscriber_email_addresses = ["TU_EMAIL@dominio.com"]  # Reemplaza con tu email
  }
}