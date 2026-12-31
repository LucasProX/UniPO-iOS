"""Offline preflight. Never contacts Apple, a school, SMS, or a UniPO server."""
import argparse
import os
import plistlib
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "ios"


def https_url(raw, api=False):
    try:
        parsed = urlsplit(raw)
        host = parsed.hostname or ""
        port = parsed.port
    except ValueError:
        return False
    if not (raw.startswith("https://") and host and "." in host and re.search("[a-z]", host)
            and re.fullmatch(r"[a-z0-9.-]+", host) and not host.endswith((".local", ".test", ".invalid", ".localhost"))
            and not parsed.username and not parsed.password and "@" not in parsed.netloc
            and "?" not in raw and "#" not in raw and not any(char.isspace() for char in raw)):
        return False
    return not api or (parsed.path == "/api/v1" and port in (None, 443))


def ios_api_url(raw):
    """Device builds must not inherit the simulator's example endpoint."""
    if not https_url(raw, api=True):
        return False
    parsed = urlsplit(raw)
    host = parsed.hostname
    if any(host == suffix or host.endswith("." + suffix)
           for suffix in ("example.org", "example.net", "example.com", "example")):
        return False
    return (len(host) <= 253
            and re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+(?::443)?", parsed.netloc) is not None
            and all(len(label) <= 63 and not label.startswith("-") and not label.endswith("-")
                    for label in host.split(".")))


def ios_checks(env):
    errors = []
    url = env.get("UNIPO_API_BASE_URL", env.get("UNIPO_RELEASE_API_URL", ""))
    team = env.get("DEVELOPMENT_TEAM", env.get("UNIPO_RELEASE_TEAM", ""))
    if not ios_api_url(url) or url != env.get("UNIPO_RELEASE_API_URL", url):
        errors.append("UNIPO_RELEASE_API_URL 须为正式 HTTPS 域名，路径为 /api/v1，且与 UNIPO_API_BASE_URL 一致")
    if (not re.fullmatch(r"[A-Z0-9]{10}", team) or team == "CI00000000"
            or team != env.get("UNIPO_RELEASE_TEAM", team)):
        errors.append("UNIPO_RELEASE_TEAM 须为正式 Apple Developer 团队标识，且与 DEVELOPMENT_TEAM 一致")
    if env.get("XCODE_XCCONFIG_FILE"):
        errors.append("请先移除 XCODE_XCCONFIG_FILE 外部构建设置覆盖")
    if env.get("CODE_SIGNING_ALLOWED", "YES") != "YES" or env.get("PRODUCT_BUNDLE_IDENTIFIER", "com.unipo.app") != "com.unipo.app":
        errors.append("正式包须签名并使用 com.unipo.app")
    info = IOS / "UniPO/Resources/Info.plist"
    entitlement = IOS / "UniPO/UniPO.release.entitlements"
    for name, path in [("INFOPLIST_FILE", info), ("CODE_SIGN_ENTITLEMENTS", entitlement)]:
        if name in env and (IOS / env[name]).resolve() != path.resolve():
            errors.append(name + " 未使用正式配置")
    with info.open("rb") as stream:
        plist = plistlib.load(stream)
    if "NSAppTransportSecurity" in plist or plist.get("API_BASE_URL") != "$(UNIPO_API_BASE_URL)":
        errors.append("正式 Info.plist 不允许 HTTP 例外或固定 API")
    with entitlement.open("rb") as stream:
        if plistlib.load(stream).get("aps-environment") != "production":
            errors.append("正式推送权限环境配置错误")
    return errors


def backend_checks(env):
    errors = []
    for name in ("SMS_GATEWAY_TOKEN", "SMS_SENDER_ID", "JWT_SECRET", "BOOTSTRAP_ADMIN_PASSWORD", "SMTP_HOST",
                 "SMTP_USERNAME", "SMTP_PASSWORD", "SPRING_DATASOURCE_URL", "MINIO_BUCKET", "MINIO_ACCESS_KEY",
                 "MINIO_SECRET_KEY", "APNS_TEAM_ID", "APNS_KEY_ID", "APNS_KEY_PATH"):
        if not env.get(name, "").strip():
            errors.append(name + " 未设置")
    for name in ("SMS_MOCK_ACCEPT_ANY_CODE", "VERIFICATION_MOCK_ACCEPT_ANY_CODE", "BOOTSTRAP_SEED_DEMO_DATA"):
        if env.get(name, "false").strip().lower() != "false":
            errors.append(name + " 必须关闭")
    for name in ("AUTH_COOKIE_SECURE", "RATE_LIMIT_ENABLED", "APNS_ENABLED", "APNS_PRODUCTION"):
        if env.get(name, "").strip().lower() != "true":
            errors.append(name + " 必须开启")
    profiles = {p.strip().lower() for p in env.get("SPRING_PROFILES_ACTIVE", "").split(",")}
    if profiles & {"local", "dev", "test"}:
        errors.append("SPRING_PROFILES_ACTIVE 包含开发环境")
    if not https_url(env.get("SMS_GATEWAY_URL", "")):
        errors.append("SMS_GATEWAY_URL 应为 HTTPS 域名，不能带账号、查询串或片段")
    if not re.fullmatch(r"[!-~]{16,2048}", env.get("SMS_GATEWAY_TOKEN", "")):
        errors.append("SMS_GATEWAY_TOKEN 格式不正确")
    if env.get("APNS_TOPIC", "com.unipo.app") != "com.unipo.app":
        errors.append("APNS_TOPIC 不匹配")
    if len(env.get("JWT_SECRET", "")) < 32 or not 32 <= len(env.get("BOOTSTRAP_ADMIN_PASSWORD", "").encode()) <= 72:
        errors.append("JWT_SECRET 或 BOOTSTRAP_ADMIN_PASSWORD 长度不合规")
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("scope", choices=["ios", "backend", "all"])
    scope = parser.parse_args().scope
    errors = []
    if scope in ("ios", "all"):
        errors.extend(ios_checks(os.environ))
    if scope in ("backend", "all"):
        errors.extend(backend_checks(os.environ))
    for error in errors:
        print("error: " + error, file=sys.stderr)
    if not errors:
        print("离线配置检查通过。仍需核对签名、网关回执、证书链、推送与真机表现。")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
