# =====================================================
# Configuración del Backend (S3 con lockfile local)
# =====================================================
terraform {
  backend "s3" {
    bucket         = "central-tfstate-estanix-871696174477"
    key            = "minecraft-infra/terraform.state"
    region         = "us-east-1"
    encrypt        = true
    use_lockfile   = true
  }
}

# =====================================================
# Proveedor AWS
# =====================================================
provider "aws" {
  region = var.aws_region
  profile = var.aws_profile
}

# =====================================================
# Data Sources - Obtener recursos default de AWS
# =====================================================
data "aws_vpc" "default" {
  default = true
}

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_subnet" "default" {
  vpc_id = data.aws_vpc.default.id
  availability_zone = data.aws_availability_zones.available.names[0]
}

# Obtener todas las route tables de la VPC por defecto
data "aws_route_tables" "default" {
  vpc_id = data.aws_vpc.default.id
}

# =====================================================
# S3 Gateway Endpoint - Acceso privado a S3
# =====================================================
resource "aws_vpc_endpoint" "s3_gateway" {
  vpc_id       = data.aws_vpc.default.id
  service_name = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"

  # Asociar el endpoint a todas las route tables de la VPC
  route_table_ids = data.aws_route_tables.default.ids

  # Policy por defecto (permite acceso total)
  # El control se maneja via Bucket Policy e IAM Role
  policy = <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": "*",
      "Action": "s3:*",
      "Resource": "*"
    }
  ]
}
POLICY

  tags = merge(local.tags, {
    Name = "${var.project_name}-s3-endpoint"
  })
}

# Buscar AMI más reciente de Amazon Linux 2023
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023*-kernel-6.1-x86_64"] # Asegúrate de que sea x86_64
  }
}

# =====================================================
# Variables locales
# =====================================================
locals {
  tags = {
    Project     = var.project_name
    Environment = "on-demand"
    ManagedBy   = "Terraform"
  }
}

# =====================================================
# Roles de IAM
# =====================================================

# Rol para la instancia EC2 (permite montar EBS)
resource "aws_iam_role" "ec2_role" {
  name = "${var.project_name}-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
    }]
  })

  tags = local.tags
}

# Policy para que EC2 pueda describir instancias
resource "aws_iam_role_policy" "ec2_describe" {
  name = "${var.project_name}-ec2-describe"
  role = aws_iam_role.ec2_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ec2:DescribeInstances",
        "ec2:DescribeTags",
      ]
      Resource = "*"
    }]
  })
}

# Policy para enviar métricas a CloudWatch
resource "aws_iam_role_policy" "ec2_cloudwatch_metrics" {
  name = "${var.project_name}-cloudwatch-metrics"
  role = aws_iam_role.ec2_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "cloudwatch:PutMetricData",
        "cloudwatch:SetAlarmState",
        "cloudwatch:DescribeAlarms"
      ]
      Resource = "*"
    }]
  })
}

# Policy para leer archivos de S3
resource "aws_iam_role_policy" "ec2_s3_read" {
  name = "${var.project_name}-s3-read"
  role = aws_iam_role.ec2_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:ListBucket"]
      Resource = [
        "arn:aws:s3:::minecraft-data-estanix-871696174477",
        "arn:aws:s3:::minecraft-data-estanix-871696174477/*"
      ]
    }]
  })
}


# Profile de instancia
resource "aws_iam_instance_profile" "ec2_profile" {
  name = "${var.project_name}-profile"
  role = aws_iam_role.ec2_role.name
}

# Rol para la Lambda
resource "aws_iam_role" "lambda_role" {
  name = "${var.project_name}-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "lambda.amazonaws.com"
      }
    }]
  })

  tags = local.tags
}

# Policy para que Lambda pueda iniciar instancias EC2
resource "aws_iam_role_policy" "lambda_start_ec2" {
  name = "${var.project_name}-lambda-start-ec2"
  role = aws_iam_role.lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ec2:StartInstances",
        "ec2:DescribeInstances"
      ]
      Resource = "*"
    }]
  })
}

# Policy para que Lambda pueda leer budgets
resource "aws_iam_role_policy" "lambda_budgets" {
  name = "${var.project_name}-lambda-budgets"
  role = aws_iam_role.lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "budgets:ViewBudget",
        "budgets:DescribeBudget"
      ]
      Resource = "*"
    }]
  })
}

# Attachment de AWSLambdaBasicExecutionRole (permite logs en CloudWatch)
resource "aws_iam_role_policy_attachment" "lambda_basic_execution" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# =====================================================
# Security Group
# =====================================================
resource "aws_security_group" "minecraft" {
  name        = "${var.project_name}-sg"
  description = "Security group para servidor Minecraft"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "Minecraft TCP"
    from_port   = 25565
    to_port     = 25565
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Salida completa"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = local.tags
}

# =====================================================
# EIP (Elastic IP) - se asocia directamente a la instancia
# =====================================================
resource "aws_eip" "minecraft_eip" {
  domain = "vpc"
  instance = aws_instance.minecraft_server.id

  tags = merge(local.tags, {
    Name = "${var.project_name}-eip"
  })
}

# =====================================================
# Volumen EBS para datos de Minecraft
# =====================================================
resource "aws_ebs_volume" "minecraft_data" {
  availability_zone = data.aws_subnet.default.availability_zone
  size             = var.volume_size
  type             = var.volume_type

  tags = merge(local.tags, {
    Name = "${var.project_name}-data-volume"
  })
}

# Attachment del volumen EBS con delete_on_termination = false
resource "aws_volume_attachment" "ebs_attachment" {
  device_name = "/dev/sdb"
  volume_id   = aws_ebs_volume.minecraft_data.id
  instance_id = aws_instance.minecraft_server.id
}

# =====================================================
# CloudWatch Custom Metric - PlayerCount
# =====================================================
# La métrica se envía desde la EC2, no se crea aquí directamente
# Pero podemos crear un dashboard para visualización

# =====================================================
# CloudWatch Alarm - Stop EC2 when no players
# =====================================================
resource "aws_cloudwatch_metric_alarm" "no_players_alarm" {
  alarm_name          = "${var.project_name}-no-players-stop"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "PlayerCount"
  namespace           = "Minecraft/Server"
  period              = 300  # 5 minutos
  statistic           = "Maximum"
  threshold           = 1   # Si player count < 1 (es decir, 0)
  alarm_description   = "Alarma que para la instancia cuando no hay jugadores por 10 minutos"
  

  treat_missing_data = "missing"

  dimensions = {
    InstanceId = aws_instance.minecraft_server.id
  }

  # Acción de EC2 Stop (no Terminate)
  alarm_actions = ["arn:aws:automate:${var.aws_region}:ec2:stop"]

  tags = local.tags
}

# =====================================================
# Instancia EC2
# =====================================================
resource "aws_instance" "minecraft_server" {
  ami           = data.aws_ami.al2023.id
  instance_type = var.instance_type
  subnet_id     = data.aws_subnet.default.id
  iam_instance_profile = aws_iam_instance_profile.ec2_profile.name
  key_name      = var.ssh_key_name
  vpc_security_group_ids = [aws_security_group.minecraft.id]

  # El EIP se asocia directamente (ver recurso aws_eip)

  user_data = templatefile("${path.module}/../scripts/user-data.sh", {
    project_name = var.project_name
  })
  user_data_replace_on_change = true
  # Etiquetar volumen raíz (mínimo 30GB por el snapshot de AL2023)
  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }

  # El volumen de datos se adjunta via aws_volume_attachment (con delete_on_termination=false)

  tags = merge(local.tags, {
    Name = "${var.project_name}-instance"
  })

  # Lifecycle parastop a.instance = true
  lifecycle {
    create_before_destroy = true
  }
}

# =====================================================
# Lambda para iniciar instancia
# =====================================================

# Packear la función Lambda
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_file = "${path.module}/../lambda/start_instance.py"
  output_path = "${path.module}/lambda_function.zip"
}

resource "aws_lambda_function" "start_instance" {
  filename         = data.archive_file.lambda_zip.output_path
  function_name    = "${var.project_name}-start-function"
  role            = aws_iam_role.lambda_role.arn
  handler         = "start_instance.lambda_handler"
  runtime         = "python3.11"
  timeout         = 30  # 30 segundos
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256

  environment {
    variables = {
      INSTANCE_ID = aws_instance.minecraft_server.id
    }
  }

  depends_on = [aws_iam_role_policy.lambda_start_ec2]

  tags = local.tags
}

# Function URL para invocar Lambda públicamente
resource "aws_lambda_function_url" "start_instance_url" {
  function_name      = aws_lambda_function.start_instance.function_name
  authorization_type = "NONE"  # Público - cambiar a AWS_IAM si se requiere auth

  cors {
    allow_credentials = true
    allow_origins     = ["*"]
    allow_methods     = ["GET", "POST"]
    allow_headers     = ["*"]
  }
}

# Nota: No se necesita aws_lambda_permission para Function URL pública
# La authorization_type = "NONE" en aws_lambda_function_url ya permite acceso público

