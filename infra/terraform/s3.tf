resource "aws_s3_bucket" "files" {
  bucket_prefix = "assistant-${var.env}-files-"
}

resource "aws_s3_bucket" "backups" {
  provider      = aws.backup
  bucket_prefix = "assistant-${var.env}-backups-"
}

resource "aws_s3_bucket_versioning" "backups" {
  provider = aws.backup
  bucket   = aws_s3_bucket.backups.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  provider = aws.backup
  bucket   = aws_s3_bucket_versioning.backups.bucket

  rule {
    id     = "daily-backups"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}
