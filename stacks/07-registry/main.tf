# -----------------------------------------------------------------------------
# 07-registry (R&D account, eu-central-1): PERSISTENT, like 05 and 06. Not part of
# make sleep / down: the DR image is built once per app version and stays here
# (a few MB, cents a month), so make wake does not rebuild it.
#   - immutable tags: a tag (= hash of the files in the image) can never be overwritten
#   - scan on push: ECR basic scanning reports known CVEs in the image (CISO 4)
#   - encrypted at rest (CISO 5), only the last 5 images kept
# Pushed by scripts/dr-image.sh (make dr-image); pulled by the Fargate tasks of 80-dr
# through the VPC interface endpoints.
# -----------------------------------------------------------------------------
resource "aws_ecr_repository" "dr" {
  name                 = "lovely/retro-site-dr"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # lab: destroying the stack also removes the images

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "dr" {
  repository = aws_ecr_repository.dr.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep the last 5 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 5
      }
      action = { type = "expire" }
    }]
  })
}

output "dr_repository_url" {
  value = aws_ecr_repository.dr.repository_url
}

output "dr_repository_name" {
  value = aws_ecr_repository.dr.name
}
