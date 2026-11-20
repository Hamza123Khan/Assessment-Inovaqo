output "application_url" {
  description = "Public ALB DNS URL to test the live web application"
  value       = "http://${module.alb.dns_name}"
}

output "rds_endpoint" {
  description = "RDS database endpoint address"
  value       = module.rds.db_instance_address
}   

output "static_assets_bucket" {
  description = "S3 bucket name for static assets"
  value       = module.static_assets_bucket.s3_bucket_id
}