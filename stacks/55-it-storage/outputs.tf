output "buckets" {
  value = local.buckets
}

output "kms_key_arns" {
  value = {
    use1 = aws_kms_key.shared.arn
    euc1 = aws_kms_replica_key.eu.arn
    use2 = aws_kms_replica_key.use2.arn
  }
}

output "console_links" {
  description = "Users open THEIR folder directly (listing the bucket root is denied on purpose)"
  value = {
    for f, _ in local.folders :
    f => "https://s3.console.aws.amazon.com/s3/buckets/${local.buckets.use1}?prefix=${urlencode("${f}/")}"
  }
}
