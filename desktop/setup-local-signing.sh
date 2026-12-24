#!/bin/bash
# 在本机登录钥匙串创建固定的代码签名证书，并把 40 位指纹写入 desktop/signing-identity。
# 证书私钥只留在钥匙串；脚本不会打印私钥或导出文件。重复运行会复用已有证书。
set -euo pipefail
cd "$(dirname "$0")"
name="${1:-Zhijia Local Signing}"
keychain="$HOME/Library/Keychains/login.keychain-db"

find_id() {
  local mode="$1"
  security find-identity ${mode:+-$mode} -p codesigning 2>/dev/null |
    awk -v n="\"$name\"" 'index($0,n) {print $2; exit}'
}

identity="$(find_id v || true)"
if [[ -z "$identity" ]]; then
  identity="$(find_id "" || true)"
fi
if [[ -z "$identity" ]]; then
  work="$(mktemp -d "${TMPDIR:-/tmp}/zhijia-signing.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  cat > "$work/openssl.cnf" <<'CNF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=Zhijia Local Signing
[ext]
basicConstraints=critical,CA:TRUE
keyUsage=critical,digitalSignature,keyCertSign
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid:always
CNF
  if ! command -v openssl >/dev/null 2>&1; then
    echo "缺少 openssl，无法创建本机签名证书。也可以在“钥匙串访问”里手动创建代码签名证书。" >&2
    exit 1
  fi
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$work/key.pem" -out "$work/cert.pem" \
    -days 3650 -config "$work/openssl.cnf" >/dev/null 2>&1
  # 临时口令只用于本次 p12 导入，不写入文件或日志。
  pw="$(openssl rand -hex 16)"
  openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/cert.p12" \
    -name "$name" -passout "pass:$pw" >/dev/null 2>&1
  security import "$work/cert.p12" -k "$keychain" -P "$pw" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  identity="$(find_id v || true)"
  if [[ -z "$identity" ]]; then
    identity="$(find_id "" || true)"
  fi
fi

if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
  echo "未能取得证书指纹。请打开“钥匙串访问”确认证书 $name 已存在并受信任。" >&2
  exit 1
fi
printf '%s\n' "$identity" > signing-identity
echo "签名证书 $name 指纹：$identity"
if [[ -z "$(find_id v || true)" ]]; then
  echo "说明：证书尚未标为系统信任；本机签名与 codesign --verify --strict 仍可通过。"
  echo "若钥匙串“始终允许”未生效，请在“钥匙串访问”里双击该证书 → 信任 → 始终信任（需登录密码）。"
fi
echo "已写入 desktop/signing-identity。之后直接执行 bash build.sh 与 bash build.sh --install 即可。"
echo "首次用该证书启动后，在钥匙串授权弹窗点“始终允许”，后续同证书更新不再询问。"
