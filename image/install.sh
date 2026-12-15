#!/bin/bash
set -euo pipefail
exec > >(tee -a /var/log/claude-image-build.log /dev/console) 2>&1
trap 'printf "\nCLAUDE_IMAGE_FAILED line=%s\n" "$LINENO"' ERR

# Space-separated apt packages added to the image (language runtimes, build tools).
extra_packages=''

export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=3 update -qq
# Workstations cannot reach any package source, so the image must carry the current OS updates.
apt-get -o DPkg::Lock::Timeout=180 upgrade -y -qq
# shellcheck disable=SC2086
apt-get -o DPkg::Lock::Timeout=180 install -y -qq ca-certificates curl gnupg git unzip $extra_packages
cli_dir=$(mktemp -d)
# Public key from https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html
cat > "$cli_dir/awscli.asc" <<'KEY'
-----BEGIN PGP PUBLIC KEY BLOCK-----

mQINBF2Cr7UBEADJZHcgusOJl7ENSyumXh85z0TRV0xJorM2B/JL0kHOyigQluUG
ZMLhENaG0bYatdrKP+3H91lvK050pXwnO/R7fB/FSTouki4ciIx5OuLlnJZIxSzx
PqGl0mkxImLNbGWoi6Lto0LYxqHN2iQtzlwTVmq9733zd3XfcXrZ3+LblHAgEt5G
TfNxEKJ8soPLyWmwDH6HWCnjZ/aIQRBTIQ05uVeEoYxSh6wOai7ss/KveoSNBbYz
gbdzoqI2Y8cgH2nbfgp3DSasaLZEdCSsIsK1u05CinE7k2qZ7KgKAUIcT/cR/grk
C6VwsnDU0OUCideXcQ8WeHutqvgZH1JgKDbznoIzeQHJD238GEu+eKhRHcz8/jeG
94zkcgJOz3KbZGYMiTh277Fvj9zzvZsbMBCedV1BTg3TqgvdX4bdkhf5cH+7NtWO
lrFj6UwAsGukBTAOxC0l/dnSmZhJ7Z1KmEWilro/gOrjtOxqRQutlIqG22TaqoPG
fYVN+en3Zwbt97kcgZDwqbuykNt64oZWc4XKCa3mprEGC3IbJTBFqglXmZ7l9ywG
EEUJYOlb2XrSuPWml39beWdKM8kzr1OjnlOm6+lpTRCBfo0wa9F8YZRhHPAkwKkX
XDeOGpWRj4ohOx0d2GWkyV5xyN14p2tQOCdOODmz80yUTgRpPVQUtOEhXQARAQAB
tCFBV1MgQ0xJIFRlYW0gPGF3cy1jbGlAYW1hem9uLmNvbT6JAlQEEwEIAD4CGwMF
CwkIBwIGFQoJCAsCBBYCAwECHgECF4AWIQT7Xbd/1cEYuAURraimMQrMRnJHXAUC
akV0ygUJDqP4lQAKCRCmMQrMRnJHXFHjD/9eyZLYcKuQOlLvtqSDtUBiEZf6ZZjM
i3ygYH8rJNtuToUH+HvSpe819urJCquXhDrlK6N+aqW0hCLtNABJG/vsafIgvIYJ
hSGgpgtNnQyMV1jViRWqPjbouw8OkYKBThUfT1i2Y+wn58ifs6ODBCmTexWtXspA
Si+Gt49xDOW0APmbOPnI+a4HJW6tVEo6MWS0WjzpiBayR3d1A4pt4YrPfSdDgpLo
h2SLQqlRqvvVZJaWBjhkErNFpfsBA06sDcPEOb0G8LBUbR4WOcdvhe5LubJbZuxC
AG9kNPCVeQP1ixwjgjXKysaxeQ6rv0VzIQgRp6tLVLWhy6AKDNvLjFSsmXZ1Wl08
Y/RlOHXlzLuQMRE6sR1wOdRxc9TsrNWTGiBK65cvSWOy03JeBkQQ8pesqltiyxI9
U21kkgiXtTSKNGfKK8pO27D81YANhRqPK7iTp6kuFiY2WtOg90KTMNlIT+Ff85Y2
b1rHj6Z0SrCkJujhWk3IBPic/wJgz01LEc/OAdUPlby90RJZcIBhSlWhT7mXnXIO
c0HWlNQrns2s3CTyYwZSiSlYe9ApeLwhjDo8NhbFuCAy61l6O5UsR4AfZxx/rGKv
2wFb1/RN/P4gNe6vmxZAPjR0AQcwD3tc2McimOLr/22kmPz8IH3I0X7WoSFr0Biz
E91G7bb0hOb/cA==
=knv7
-----END PGP PUBLIC KEY BLOCK-----
KEY
export GNUPGHOME="$cli_dir/gnupg"
install -d -m 0700 "$GNUPGHOME"
gpg --batch --import "$cli_dir/awscli.asc"
cli_fingerprint=$(gpg --batch --with-colons --fingerprint | awk -F: '$1 == "fpr" { print $10; exit }')
test "$cli_fingerprint" = 'FB5DB77FD5C118B80511ADA8A6310ACC4672475C'
curl -fsSL --retry 3 https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o "$cli_dir/awscliv2.zip"
curl -fsSL --retry 3 https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip.sig -o "$cli_dir/awscliv2.sig"
gpg --batch --verify "$cli_dir/awscliv2.sig" "$cli_dir/awscliv2.zip"
unset GNUPGHOME
unzip -q "$cli_dir/awscliv2.zip" -d "$cli_dir"
"$cli_dir/aws/install"
rm -rf "$cli_dir"
install -d -m 0755 /etc/apt/keyrings
curl -fsSL --retry 3 https://downloads.claude.ai/keys/claude-code.asc -o /etc/apt/keyrings/claude-code.asc
# Pin the publisher key so a substituted key on the download host is rejected.
fingerprint=$(gpg --batch --with-colons --show-keys /etc/apt/keyrings/claude-code.asc | awk -F: '$1 == "fpr" { print $10; exit }')
test "$fingerprint" = '31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE'
# signed-by trusts every key in the file, so the file must hold exactly one primary key.
test "$(gpg --batch --with-colons --show-keys /etc/apt/keyrings/claude-code.asc | grep -c '^pub:')" = 1
printf '%s\n' 'deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main' > /etc/apt/sources.list.d/claude-code.list
apt-get -o Acquire::Retries=3 update -qq
apt-get -o DPkg::Lock::Timeout=180 install -y -qq claude-code

cat > /etc/ssh/sshd_config.d/00-bedrock-private-workstation.conf <<'EOF'
AuthorizedKeysFile /etc/ssh/authorized_keys/%u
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
cloud-init clean --logs --machine-id
sync
printf 'CLAUDE_IMAGE_READY version=%s\n' "$installed_version"
