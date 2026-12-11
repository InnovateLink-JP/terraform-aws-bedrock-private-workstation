#!/bin/bash
set -euo pipefail
exec > >(tee -a /var/log/claude-image-build.log /dev/console) 2>&1
trap 'printf "\nCLAUDE_IMAGE_FAILED line=%s\n" "$LINENO"' ERR

export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=3 update -qq
apt-get -o DPkg::Lock::Timeout=180 install -y -qq ca-certificates curl gnupg git unzip
cli_dir=$(mktemp -d)
curl -fsSL --retry 3 https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o "$cli_dir/awscliv2.zip"
unzip -q "$cli_dir/awscliv2.zip" -d "$cli_dir"
"$cli_dir/aws/install"
rm -rf "$cli_dir"
install -d -m 0755 /etc/apt/keyrings
curl -fsSL --retry 3 https://downloads.claude.ai/keys/claude-code.asc -o /etc/apt/keyrings/claude-code.asc
# Pin the publisher key so a substituted key on the download host is rejected.
fingerprint=$(gpg --batch --with-colons --show-keys /etc/apt/keyrings/claude-code.asc | awk -F: '$1 == "fpr" { print $10; exit }')
test "$fingerprint" = '31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE'
printf '%s\n' 'deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main' > /etc/apt/sources.list.d/claude-code.list
apt-get -o Acquire::Retries=3 update -qq
apt-get -o DPkg::Lock::Timeout=180 install -y -qq claude-code

cat > /etc/ssh/sshd_config.d/00-bedrock-private-workstation.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
DisableForwarding yes
EOF
install -d -m 0755 /run/sshd
/usr/sbin/sshd -t
# Each workstation generates its own host keys on first boot instead of sharing the image's.
rm -f /etc/ssh/ssh_host_*
apt-get clean
installed_version=$(claude --version)
printf 'CLAUDE_IMAGE_READY version=%s\n' "$installed_version"
cloud-init clean --logs --machine-id
