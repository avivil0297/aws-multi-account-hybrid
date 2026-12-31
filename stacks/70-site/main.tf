# -----------------------------------------------------------------------------
# 70-site (R&D account, us-east-1): the Lovely site = "16-BIT PLAYGROUND" (retro-site),
# a two-tier web app. Source: app/retro-site/ in this repo.
#
#   main.tf      data tier: Aurora MySQL
#   efs.tf       shared file system (cloud save states)
#   artifacts.tf S3 bucket the servers download the app from
#   web.tf       launch template + Auto Scaling group
#   edge.tf      ALB + origin record (CloudFront and WAF live in 06-edge)
#
#     R&D 2-3 two tiers, EC2 + DB + shared file system
#     R&D 4  relational + highly available  -> Aurora MySQL, writer AZ a + reader AZ b, 6-way storage
#     R&D 5  offload the primary            -> the leaderboard reads from the Aurora reader endpoint
#     R&D 9  no hard-coded credentials      -> RDS-managed master password in Secrets Manager
#     R&D 10 automatic rotation             -> Secrets Manager rotates it; the app re-reads on auth error
#     CISO 5 encryption at rest / transit   -> storage_encrypted (KMS), TLS with CA verification
#   Lives in the private subnets of the site VPC (stack 10). Destroyed by make down.
# -----------------------------------------------------------------------------
data "terraform_remote_state" "hub" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/10-hub.tfstate"
    region = "us-east-1"
  }
}

locals {
  hub = data.terraform_remote_state.hub.outputs
}

# ---------------- Security groups ----------------
resource "aws_security_group" "web" {
  name        = "lovely-site-web"
  description = "Site web servers (ASG): 443 from the ALB, 22 from EICE"
  vpc_id      = local.hub.wordpress_vpc_id
  tags        = { Name = "lovely-site-web" }
}

resource "aws_vpc_security_group_egress_rule" "web_all" {
  security_group_id = aws_security_group.web.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0" # packages/npm via the central NAT, Aurora, EFS, Secrets Manager, S3 endpoint
}

resource "aws_security_group" "db" {
  name        = "lovely-site-db"
  description = "Aurora MySQL: 3306 only from the web tier"
  vpc_id      = local.hub.wordpress_vpc_id
  tags        = { Name = "lovely-site-db" }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_web" {
  security_group_id            = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  referenced_security_group_id = aws_security_group.web.id
}

# ---------------- Aurora MySQL (Serverless v2) ----------------
# Why Aurora and not RDS MySQL (2026-12-04): RDS MySQL refuses a read replica when the master
# password is managed by RDS in Secrets Manager. In Aurora the reader is part of the cluster
# (same credentials), so R&D 4, 5, 9 and 10 all work together.
# Not an Aurora Global Database on purpose (2026-12-13): a global cluster cannot use the
# RDS-managed password (R&D 9/10). The DR region runs the site in backup mode instead.
resource "aws_db_subnet_group" "site" {
  name        = "lovely-site"
  description = "Private subnets of the site VPC, one per AZ"
  subnet_ids  = local.hub.private_subnet_ids
}

data "aws_rds_engine_version" "aurora_mysql" {
  engine       = "aurora-mysql"
  default_only = true # the current default Aurora MySQL 3 (MySQL 8.0 compatible)
}

resource "aws_rds_cluster" "site" {
  cluster_identifier = "lovely-site"
  engine             = "aurora-mysql"
  engine_mode        = "provisioned" # required for Serverless v2 instances
  engine_version     = data.aws_rds_engine_version.aurora_mysql.version

  database_name               = var.db_name
  master_username             = var.db_username
  manage_master_user_password = true # RDS stores it in Secrets Manager and rotates it

  db_subnet_group_name   = aws_db_subnet_group.site.name
  vpc_security_group_ids = [aws_security_group.db.id]
  storage_encrypted      = true # KMS (aws/rds)

  serverlessv2_scaling_configuration {
    min_capacity = var.aurora_min_acu
    max_capacity = var.aurora_max_acu
  }

  backup_retention_period = 1
  apply_immediately       = true

  # Lab: rebuilt by make wake, destroyed by make down
  deletion_protection = false
  skip_final_snapshot = true

  tags = { Name = "lovely-site" }
}

resource "aws_rds_cluster_instance" "writer" {
  identifier           = "lovely-site-1"
  cluster_identifier   = aws_rds_cluster.site.id
  engine               = aws_rds_cluster.site.engine
  engine_version       = aws_rds_cluster.site.engine_version
  instance_class       = "db.serverless"
  availability_zone    = local.hub.azs[0]
  promotion_tier       = 0
  publicly_accessible  = false
  db_subnet_group_name = aws_db_subnet_group.site.name
  apply_immediately    = true
  tags                 = { Name = "lovely-site-1", Role = "writer" }
}

resource "aws_rds_cluster_instance" "reader" {
  identifier           = "lovely-site-2"
  cluster_identifier   = aws_rds_cluster.site.id
  engine               = aws_rds_cluster.site.engine
  engine_version       = aws_rds_cluster.site.engine_version
  instance_class       = "db.serverless"
  availability_zone    = local.hub.azs[1]
  promotion_tier       = 1
  publicly_accessible  = false
  db_subnet_group_name = aws_db_subnet_group.site.name
  apply_immediately    = true
  tags                 = { Name = "lovely-site-2", Role = "reader" }

  depends_on = [aws_rds_cluster_instance.writer] # the first instance becomes the writer
}
