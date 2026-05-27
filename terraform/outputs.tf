# =====================================================
# Outputs - Información post-deploy
# =====================================================

output "lambda_start_url" {
  description = "URL pública de la función Lambda para iniciar el servidor"
  value       = aws_lambda_function_url.start_instance_url.function_url
}

output "ec2_instance_id" {
  description = "ID de la instancia EC2"
  value       = aws_instance.minecraft_server.id
}

output "ec2_public_ip" {
  description = "IP pública fija (EIP) del servidor"
  value       = aws_eip.minecraft_eip.public_ip
}

output "eip_allocation_id" {
  description = "ID de asignación del EIP"
  value       = aws_eip.minecraft_eip.allocation_id
}

output "ebs_volume_id" {
  description = "ID del volumen EBS para datos"
  value       = aws_ebs_volume.minecraft_data.id
}

output "security_group_id" {
  description = "ID del Security Group"
  value       = aws_security_group.minecraft.id
}

output "minecraft_port" {
  description = "Puerto del servidor Minecraft"
  value       = 25565
}

output "ssh_port" {
  description = "Puerto SSH"
  value       = 22
}

output "cloudwatch_alarm_name" {
  description = "Nombre de la CloudWatch Alarm para auto-stop"
  value       = aws_cloudwatch_metric_alarm.no_players_alarm.alarm_name
}

output "cloudwatch_metric_namespace" {
  description = "Namespace de la métrica PlayerCount"
  value       = "Minecraft/Server"
}