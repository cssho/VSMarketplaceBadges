# ----------------------------------------------------------------------------
# 証明書と DNS
#
# 対象は apex ドメイン (vsmarketplacebadges.dev)。サブドメインではないため CNAME が使えず、
# CloudFront を向けるには ALIAS が要る。ゾーンは Gandi LiveDNS から移管済み。
#
# メールと www / blog / webmail は使っていないため、Gandi から引き継いだレコードは削除済み。
#
# 別のレジストラから移管し直す場合の順序は README.md「段階移行の手順」を参照。ACM の DNS 検証は
# 権威 DNS を見るため、NS を移す前に証明書を通しておく必要がある。
# ----------------------------------------------------------------------------

# ----------------------------------------------------------------------------
# ACM 証明書 (us-east-1)
# ----------------------------------------------------------------------------
resource "aws_acm_certificate" "this" {
  count    = var.enable_custom_domain ? 1 : 0
  provider = aws.us_east_1

  domain_name       = var.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

# 検証は権威 DNS 上のレコードを見て行われる。NS 移管前は Gandi に手で入れる必要があるため、
# ここでは Route 53 のレコードではなく証明書自身が要求する FQDN を渡して発行完了を待つだけに
# している。こうしておくと移管の前後どちらでも同じコードで通る。
resource "aws_acm_certificate_validation" "this" {
  count    = var.enable_custom_domain ? 1 : 0
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [for o in aws_acm_certificate.this[0].domain_validation_options : o.resource_record_name]
}

# ----------------------------------------------------------------------------
# Route 53 ホストゾーン
#
# manage_dns = true にしてもレジストラの NS を変えるまでは誰も参照しない。
# 先に作って中身を突き合わせ、確認できてから NS を切り替えるための段取り。
# ----------------------------------------------------------------------------
resource "aws_route53_zone" "main" {
  count = var.manage_dns ? 1 : 0

  name    = var.domain_name
  comment = "Migrated from Gandi LiveDNS"
}

locals {
  zone_id = var.manage_dns ? aws_route53_zone.main[0].zone_id : null
}

# --- バッジ配信 -------------------------------------------------------------
# apex から CloudFront への ALIAS。CloudFront に固定 IP は無いので ALIAS 以外に手段がない。
resource "aws_route53_record" "apex" {
  count = var.manage_dns ? 1 : 0

  zone_id = local.zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.badges.domain_name
    zone_id                = aws_cloudfront_distribution.badges.hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "apex_ipv6" {
  count = var.manage_dns ? 1 : 0

  zone_id = local.zone_id
  name    = var.domain_name
  type    = "AAAA"

  alias {
    name                   = aws_cloudfront_distribution.badges.domain_name
    zone_id                = aws_cloudfront_distribution.badges.hosted_zone_id
    evaluate_target_health = false
  }
}

# --- TXT ---------------------------------------------------------------------
# このドメインではメールを使わない。SPF の -all は、ドメインを騙った送信を受信側に拒否させる
# ためのもので、メール未使用でも消さないこと。もう 1 件は Google Search Console の所有権確認。
resource "aws_route53_record" "txt" {
  count = var.manage_dns ? 1 : 0

  zone_id = local.zone_id
  name    = var.domain_name
  type    = "TXT"
  ttl     = 10800
  records = [
    "v=spf1 -all",
    "google-site-verification=ADFZnYpkNQq6LmqCTn8BNoFOoTdwXjDFUSiq_D1eNkw",
  ]
}

# --- 証明書の検証レコード ---------------------------------------------------
# NS 移管前は Gandi 側の手動レコードで検証される。移管後は自動更新のためにこちらが要る。
resource "aws_route53_record" "acm_validation" {
  for_each = var.manage_dns && var.enable_custom_domain ? {
    for o in aws_acm_certificate.this[0].domain_validation_options : o.domain_name => o
  } : {}

  zone_id         = local.zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}
