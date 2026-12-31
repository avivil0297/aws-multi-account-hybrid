# -----------------------------------------------------------------------------
# 55-it-storage: the Lovely shared-documents bucket (IT architecture demands for resource
# sharing 1-8). PERSISTENT like 05/06/07: not touched by make sleep / make down (costs cents,
# and objects under Object Lock cannot be deleted for 10 days anyway).
#
#   lovely-shared-<it>-use1  main bucket, folders IT/ R&D/ DevOps/            (sharing 1, 2, 3, 6)
#   lovely-shared-<it>-euc1  active copy in Europe, two-way CRR with use1      (sharing 7)
#   lovely-vault-<it>-use2   DR copy in a third region, Glacier Instant Retrieval,
#                            Object Lock GOVERNANCE 10 days, filled only by
#                            replication from both shared buckets               (sharing 4, 5)
#   KMS: ONE multi-region customer managed key (symmetric), primary us-east-1, replicas in
#        eu-central-1 and us-east-2 = same key material, so replicas decrypt anywhere (2).
#   IAM (replication role, admin EC2 role) comes from bootstrap-it (BreakGlass), not from here.
#   The admin EC2 itself (sharing 8) lives in the IT VPC, stack 50-it-network.
# -----------------------------------------------------------------------------
data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  org_id     = "o-exampleorg1"
  org_root   = "r-exmp"

  # The tree from the project PDF: one folder per OU. Access = the user's SSO (Entra ID)
  # session in an account of that OU (sharing 1).
  folders = {
    IT     = { sid = "IT", ou = "ou-exmp-it111111" }
    "R&D"  = { sid = "RnD", ou = "ou-exmp-rnd11111" }
    DevOps = { sid = "DevOps", ou = "ou-exmp-devops11" }
  }

  # Only human sessions from IAM Identity Center (federated with Entra ID).
  sso_role_arns = ["arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*"]

  buckets = {
    use1  = "lovely-shared-${local.account_id}-use1"
    euc1  = "lovely-shared-${local.account_id}-euc1"
    vault = "lovely-vault-${local.account_id}-use2"
  }

  replication_role_arn = "arn:aws:iam::${local.account_id}:role/lovely-s3-replication" # bootstrap-it
  lock_days            = 10
}
