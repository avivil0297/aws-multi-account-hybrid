output "db_endpoint" {
  description = "Aurora cluster (writer) endpoint"
  value       = aws_rds_cluster.site.endpoint
}

output "db_reader_endpoint" {
  description = "Aurora reader endpoint (read offload)"
  value       = aws_rds_cluster.site.reader_endpoint
}

output "db_engine_version" {
  value = aws_rds_cluster.site.engine_version_actual
}

output "db_name" {
  value = aws_rds_cluster.site.database_name
}

output "db_secret_arn" {
  description = "RDS-managed master credentials in Secrets Manager (JSON: username, password)"
  value       = aws_rds_cluster.site.master_user_secret[0].secret_arn
}

output "web_sg_id" {
  value = aws_security_group.web.id
}

output "efs_id" {
  value = aws_efs_file_system.site.id
}

output "asg_name" {
  value = aws_autoscaling_group.web.name
}

output "artifact_bucket" {
  value = aws_s3_bucket.artifacts.id
}

output "app_version" {
  description = "Hash of app/retro-site/ baked into the launch template"
  value       = local.app_version
}
