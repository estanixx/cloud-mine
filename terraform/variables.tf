# =====================================================
# Variables de Configuración - Servidor Minecraft AWS
# =====================================================

variable "aws_region" {
  description = "Región de AWS"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Nombre del proyecto para recursos"
  type        = string
  default     = "minecraft-server"
}

variable "instance_type" {
  description = "Tipo de instancia EC2"
  type        = string
  default     = "t3.large"
}

variable "ami_id" {
  description = "ID de la AMI (Amazon Linux 2023)"
  type        = string
  default     = "ami-0c55b159cbfafe1f0" # us-east-1 AL2023 x86_64
}

variable "volume_size" {
  description = "Tamaño del volumen EBS en GB"
  type        = number
  default     = 20
}

variable "volume_type" {
  description = "Tipo de volumen EBS"
  type        = string
  default     = "gp3"
}

variable "ssh_key_name" {
  description = "Nombre de la key pair para SSH"
  type        = string
  default     = "ec2-key"  # Opcional - dejar vacío si no se usa
}

variable "s3_bucket" {
  description = "Bucket S3 para state de Terraform"
  type        = string
  default     = "PLACEHOLDER_BUCKET_NAME"
}

variable "s3_key" {
  description = "Key del objeto en S3 para state"
  type        = string
  default     = "minecraft-infra/terraform.state"
}

variable "aws_profile" {
  description = "Perfil de AWS para autenticación"
  type        = string
  default     = "default"
}