# terraform-aws-bedrock-private-workstation

Claude Code を Amazon Bedrock 経由で使う作業環境を、AWS 上に利用者ごとに 1 組ずつ配備する Terraform module です。1 組はプライベート EC2、暗号化した作業用 EBS、Bedrock 用 IAM ロールで構成します。利用者は証明書で Client VPN に接続し、本人の SSH 鍵で専用の EC2 にログインします。EC2 からインターネットには出られず、許可した Bedrock の推論プロファイルだけを VPC エンドポイント経由で呼び出せます。

「Claude Code」は Anthropic の、「Amazon Bedrock」は AWS の製品名です。このリポジトリは Anthropic・AWS の公式のものではありません。

![専用 EC2 と AWS 側の監査ログ](docs/claude-code-dedicated-ec2.png)

[編集用 Draw.io](docs/claude-code-dedicated-ec2.drawio)

## 構成

| 区分 | 内容 |
|---|---|
| ネットワーク | 単一 AZ のプライベートサブネットに、Client VPN の ENI、EC2、Bedrock Runtime のインターフェイス VPC エンドポイントを置く。インターネットへのルートとパブリック IP はない |
| VPN | 証明書による相互認証、スプリットトンネル、セッション 8 時間。有効な証明書を持つ利用者にはサブネット全体を認可し、EC2 へのログインは利用者ごとの SSH 鍵で分ける |
| 通信の許可 | VPN → EC2 は TCP 22 だけ（SSH のポート転送は無効）。EC2 → 外部は Bedrock のエンドポイント宛て TCP 443 だけ。EC2 どうしは通信できない |
| DNS | Route 53 Resolver DNS Firewall で Bedrock Runtime の名前だけを許可し、ほかは NXDOMAIN を返す |
| Bedrock の権限 | EC2 のインスタンスプロファイルの一時認証情報を使う。IAM ロールと VPC エンドポイントポリシーの両方で、指定した推論プロファイルだけを許可する。IAM ロールの権限境界は、EC2 のインスタンスロールの認証情報で、日本向けのプロファイルを VPC エンドポイント経由で呼ぶ場合と、その推論先（東京・大阪）の基盤モデルだけを許す |
| SSH 鍵 | 公開鍵は root 所有の `/etc/ssh/authorized_keys/claude` に置く（sshd の `AuthorizedKeysFile`）。利用者は書き換えられず、鍵を足して EC2 を共有することはできない |
| Claude Code の設定 | `/etc/claude-code/managed-settings.json` で Bedrock を使い、自動更新、claude.ai のコネクタ、WebFetch・WebSearch、権限確認を省略するモードを無効にする |
| 作業領域 | `~/workspace` と `~/.claude` は暗号化した作業用 EBS。EC2 を作り直しても残り、Terraform の削除保護がある（バックアップはない）。シェルは権限を絞った `claude` ユーザーで動く |
| 監査ログ | Client VPN の接続、VPC Flow Logs、Route 53 Resolver のクエリログを CloudWatch Logs に保存する（既定 30 日）。CloudTrail は東京リージョンの管理イベントを、バージョニングを有効にした監査用 S3 に配信する |

## 防ぐもの・防がないもの

| 起こりうること | 防ぐか | 内容 |
|---|---|---|
| EC2 上のプロセスが自力で行うインターネットへの通信 | 防ぐ | ルートとパブリック IP がなく、DNS Firewall とセキュリティグループが Bedrock 以外を遮断する |
| 利用者が自分の端末を中継した通信 | 防がない | 利用者は自分の SSH セッションを使って通信を中継できる。ポート転送の無効化（`DisableForwarding`）は、利用者が自分の端末で動かす中継までは止めない |
| 許可していないモデルの呼び出し | 防ぐ | IAM ロール、VPC エンドポイントポリシー、権限境界の三重で、指定した推論プロファイルに絞る |
| 証明書のない VPN 接続、失効した証明書での接続 | 防ぐ | 相互認証と失効リスト |
| 利用者による SSH 鍵の追加（EC2 の共有） | 防ぐ | 鍵を読む場所が root 所有 |
| EC2 どうしの通信 | 防ぐ | セキュリティグループ |
| SSH 経由のデータの持ち出し（scp・sftp など） | 防がない | VPN から EC2 への SSH は許可しており、ファイルを手元に取り出せる。接続は VPN の接続ログと Flow Logs に残るが、内容は記録しない |
| プロンプトと応答の本文の記録 | 記録しない | モデル呼び出しログは設定しない |
| 管理者による成りすまし | 防がない | VPN の秘密鍵は管理者が発行するため、管理者は VPN の層では誰にでもなれる。本人かどうかは本人の SSH 鍵で確かめる |
| 同じ CA が発行したほかの証明書での VPN 接続 | 防がない | 専用の CA を使う |
| EC2 の中でのコマンド実行 | 防がない | `claude` ユーザーは自由にコマンドを実行できる。外に出られないことと、権限を絞った IAM ロールで影響を抑える |
| デプロイ用ロールの権限の悪用 | 一部だけ防ぐ | 下の制約を参照。専用の AWS アカウントで使う |
| 作業用 EBS の消失 | 防がない | 削除保護だけで、バックアップはない |

## リポジトリの構成

| パス | 種類 | 内容 |
|---|---|---|
| `*.tf`（ルート） | module | 本体。`network.tf`（VPC・VPN・VPC エンドポイント・DNS Firewall）、`workstations.tf`（利用者ごとの IAM ロール・EBS・EC2）、`audit.tf`（ログと CloudTrail） |
| `templates/workstation.sh.tftpl` | module の一部 | EC2 の初回起動スクリプト。作業用 EBS のマウント、`claude` ユーザーと SSH 鍵、Claude Code の設定、疎通試験 |
| `modules/deploy-role` | module | 本体を適用するデプロイ用ロールと、本体が作る IAM ロールの権限境界 |
| `examples/bootstrap` | 適用する構成 | `modules/deploy-role` を呼ぶ例 |
| `examples/complete` | 適用する構成 | デプロイ用ロールを引き受けて本体を呼ぶ例。スクリプトはここの出力を読む |
| `image/` | 適用する構成 | Claude Code を入れた AMI を作るときだけ一時的に適用する |
| `scripts/` | PowerShell 7 | VPN の証明書の発行・更新・失効、`.ovpn` の作成、AMI 作成の仕上げ、SSH ホスト鍵の取得、VPN と SSH の疎通試験 |

## 制約

| 項目 | 内容 |
|---|---|
| リージョン | `ap-northeast-1` だけ（provider のリージョンが違うと plan で止まる） |
| モデル | `jp.anthropic.` で始まる日本向けの推論プロファイルだけ。推論は東京か大阪で処理される |
| `name` | 英小文字・数字・ハイフンの 2〜24 文字。本体と `modules/deploy-role` に同じ値を渡す（権限境界とデプロイ用ロールがリソース名とタグで絞るため）。同じアカウントに、この module の外で作った `<name>-work-*`・`<name>-flow-logs` という IAM ロールやインスタンスプロファイルがないこと。別の配備の `name` が `<name>-work-` で始まる場合も一致するため、そのような組み合わせにしない |
| `Project` タグ | 本体が、インスタンス・作業用 EBS・セキュリティグループ・VPC・サブネットに `Project=<name>` を付ける。デプロイ用ロールはこのタグで EC2・EBS・セキュリティグループを絞る。同じ `name` を別の配備に使わない |
| state 用 S3 | 利用者が用意する。`modules/deploy-role` が付ける権限は、指定したバケットの state とロックファイルの読み書きだけ（KMS の権限は付けない） |
| デプロイ用ロール | IAM・S3・CloudTrail・ロググループは名前で、EC2 のインスタンス・EBS・セキュリティグループは `Project` タグで絞る。VPC・サブネット・ルートテーブル・VPC エンドポイント・Client VPN・フローログ・Route 53 Resolver・ログ配信は東京リージョンで絞るだけで、同じリージョンのほかのリソースも操作できる。専用の AWS アカウントで使う |
| CloudTrail | 東京リージョンの単一リージョン証跡。この module 以外のリソースの操作も記録する。IAM などのグローバルサービスのイベント（us-east-1 に記録される）は含まない |
| 監査用 S3 | バージョニングを有効にしている。ライフサイクルはない。デプロイ用ロールはバケットポリシーを変更でき、CloudTrail を停止でき、ロググループを削除できるため、監査ログを消せる |
| 作業用 EBS | 削除保護だけで、バックアップはない。必要なら管理者が AWS Backup などでスナップショットを取る |
| VPN の CA | 専用の CA を使う。ACM に登録した証明書チェーンの CA が発行した証明書は、すべて VPN に接続できる |
| VPN の証明書 | 有効期限はクライアント証明書 90 日、サーバー証明書 365 日、CA 5 年、失効リスト 5 年。期限が切れる前に「証明書の更新」の手順で更新する。サーバー証明書が切れると全員が接続できなくなる |
| OS とパッケージの更新 | EC2 は更新元に出られず、Claude Code の自動更新も無効。AMI を作り直して `workstation_ami` を変える（「OS と道具の更新」） |
| 開発ツール | AMI にあるのは git・curl・unzip・AWS CLI・Claude Code だけ。`claude` ユーザーは apt でパッケージを入れられない（sudo がなく、パッケージの配布元にも出られない）。`scp`・`sftp` で持ち込んだファイルは実行できる。必要な言語処理系などは `image/install.sh` の `extra_packages` に足して AMI を作り直す |
| ソースの持ち込み | VPN 越しの `scp`・`sftp` を使う（持ち込んだバイナリは実行できる。`DisableForwarding` はポート転送などを止めるだけで、SFTP は止めない）。EC2 は GitHub などの外部サービスに出られない |
| 費用 | Client VPN は接続していない時間も関連付けの料金がかかる |

## 前提

Terraform 1.11 以上、AWS CLI v2、OpenSSL、OpenSSH、PowerShell 7。VPN と SSH の疎通試験には Docker も使います。state を置く S3 バケットを用意しておきます。以下の例は、管理側の AWS CLI のプロファイル名が `default` の場合です。最初に `aws sts get-caller-identity` で対象のアカウントを確かめてください。

## 使い方

上から順に実行すると、疎通試験用の利用者 `developer` が接続できるところまで進みます。

### 1. デプロイ用ロールと権限境界

`examples/bootstrap/terraform.tfvars.example` を `terraform.tfvars` にコピーし、`name` と `state_bucket` を設定します。

```powershell
$env:AWS_PROFILE = 'default'
terraform -chdir=examples/bootstrap init -input=false
terraform -chdir=examples/bootstrap plan -out bootstrap.tfplan
terraform -chdir=examples/bootstrap apply bootstrap.tfplan
```

| 作るもの | 内容 |
|---|---|
| デプロイ用ロール（`<name>-terraform`） | 本体の Terraform が引き受けるロール。引き受けられるのは、この構成を適用した IAM プリンシパル（`trusted_principal_arn` で変えられる） |
| 権限境界（`<name>-service-boundary`） | デプロイ用ロールが作る IAM ロールに必ず付く。EC2 のインスタンスロールの認証情報による、日本向けの推論プロファイルの呼び出し（VPC エンドポイント経由）と、東京・大阪の Anthropic 基盤モデルの呼び出し（その推論プロファイル経由）、ログの書き込みだけを許す |

`examples/bootstrap` の state はローカルに残ります。管理者だけが読める場所に保管してください。

### 2. VPN の証明書と SSH 鍵

```powershell
.\scripts\New-VpnIdentity.ps1 -UserId developer -RegisterServer
ssh-keygen -t ed25519 -f .local/ssh-developer.key
```

初回は管理端末にこの module 専用の CA とサーバー証明書を作り、サーバー証明書を ACM に登録します。あわせて利用者の証明書も発行します。既存の CA を使う場合も専用の CA にし、その CA で発行した証明書を ACM に登録して ARN を指定します。

| ファイル | 置き場所 | 扱い |
|---|---|---|
| CA の秘密鍵、発行・失効の台帳 | `.local/pki/` | 配布しない。管理者だけが読める場所にバックアップする |
| サーバー証明書の ARN | `.local/pki/server-acm-arn.txt` | `vpn_server_certificate_arn` に使う |
| `.local/ssh-developer.key` | 管理者の端末 | 疎通試験用の利用者 `developer` の鍵。`Test-Workspace.ps1` が使う。`.pub` の内容を手順 4 の `users` に入れる |
| 利用者の SSH 鍵 | 本人の端末 | 本人が作り、`.pub` の内容だけを受け取って `users` に入れる |

### 3. Claude Code を入れた AMI

```powershell
terraform -chdir=image init -input=false
terraform -chdir=image plan -var 'region=ap-northeast-1' -out image.tfplan
terraform -chdir=image apply image.tfplan
.\scripts\Complete-Image.ps1
terraform -chdir=image plan -destroy -var 'region=ap-northeast-1' -out cleanup.tfplan
terraform -chdir=image apply cleanup.tfplan
```

ビルド専用の VPC を一時的に作り、Canonical の Ubuntu 24.04 AMI の OS を更新したうえで、AWS CLI と Claude Code を入れます。AWS CLI は公式の署名鍵（フィンガープリントを照合）で zip の署名を検証し、Claude Code は Anthropic の署名付きパッケージを使い、署名鍵のフィンガープリントを照合します。Claude Code の起動を確かめてから EC2 を停止して AMI にします。最後の適用でビルド用のリソースを削除します。AMI とスナップショットは残り、ID は `.local/ami-id.txt` に、作ったときのビルド用 EC2 の ID は `.local/ami-builder-id.txt` に保存されます。ビルド用のリソースが残っていてその ID が記録と違う場合は、新しい AMI を作って 2 つのファイルを上書きします。

### 4. module を呼ぶ

`examples/complete` で適用する場合は、`backend.tfbackend.example` を `backend.tfbackend` に、`terraform.tfvars.example` を `terraform.tfvars` にコピーして値を設定します。

| 値 | 入れる場所 | 取得元 |
|---|---|---|
| `deploy_role_arn`・`service_boundary_arn` | `terraform.tfvars` | 手順 1 の出力（`terraform -chdir=examples/bootstrap output`） |
| `assume_role` の `role_arn` | `backend.tfbackend` | `deploy_role_arn` と同じ値 |
| `key` | `backend.tfbackend` | 手順 1 の `state_key`（既定 `workstations/terraform.tfstate`）と同じ値 |
| `bucket` | `backend.tfbackend` | 手順 1 の `state_bucket` と同じ値 |
| `vpn_server_certificate_arn` | `terraform.tfvars` | `.local/pki/server-acm-arn.txt` |
| `workstation_ami` | `terraform.tfvars` | `.local/ami-id.txt` |

`users` に `developer = { ssh_public_key = "<.local/ssh-developer.key.pub の内容>" }` を入れます。

```powershell
terraform -chdir=examples/complete init '-backend-config=backend.tfbackend'
terraform -chdir=examples/complete plan '-out=deployment.tfplan'
terraform -chdir=examples/complete apply 'deployment.tfplan'
terraform -chdir=examples/complete output
```

自分の Terraform から呼ぶ場合は、provider でデプロイ用ロールを引き受け、タグでバージョンを固定します。`modules/deploy-role` は `git::https://github.com/InnovateLink-JP/terraform-aws-bedrock-private-workstation.git//modules/deploy-role?ref=v1.0.0` で呼べます。

```hcl
module "workstations" {
  source = "git::https://github.com/InnovateLink-JP/terraform-aws-bedrock-private-workstation.git?ref=v1.0.0"

  name                       = "claude-workstation"
  service_boundary_arn       = "arn:aws:iam::111111111111:policy/claude-workstation-service-boundary"
  vpn_server_certificate_arn = "arn:aws:acm:ap-northeast-1:111111111111:certificate/REPLACE"
  workstation_ami            = "ami-REPLACE"
  users = {
    developer = { ssh_public_key = "ssh-ed25519 AAAA... developer" }
  }
}
```

Bedrock のモデルによっては、初回の利用手続きが必要です。デプロイ用ロールにはモデルを購読する権限を付けていないため、管理者が事前に済ませてください。

### 5. 接続と疎通試験

EC2 の初回起動が終わってから実行します。

```powershell
.\scripts\Export-ClientVpn.ps1 -UserId developer
docker build -f scripts/VpnSmoke.Dockerfile -t bedrock-private-workstation-vpn-check:local scripts
.\scripts\Test-Workspace.ps1 -UserId developer
```

`VPN_TUNNEL=PASS` と `SSH_AND_WORKSPACE_MOUNT=PASS` が出れば、VPN と SSH で `claude` ユーザーの作業領域に入れています。

`examples/complete` 以外から適用している場合は、スクリプトに `-ConfigDir <そのフォルダ>` を渡します。そのフォルダの構成は、module の `vpn_endpoint_id` と `workstations` を同じ名前で output している必要があります。

## 入力

| 変数 | 既定値 | 内容 |
|---|---|---|
| `name` | なし | リソース名の接頭辞。`Project` タグの値にもなる |
| `vpn_server_certificate_arn` | なし | ACM に登録したサーバー証明書の ARN。その証明書チェーンでクライアント証明書も検証する |
| `workstation_ami` | なし | 手順 3 で作った AMI の ID |
| `users` | なし | 利用者 ID（英小文字・数字・ハイフン、32 文字まで）と Ed25519 の SSH 公開鍵。公開鍵は利用者ごとに別にする |
| `service_boundary_arn` | `null` | 本体が作る IAM ロールに付ける権限境界。`modules/deploy-role` の出力を渡す |
| `model_id` | `jp.anthropic.claude-haiku-5-5` | Claude Code の起動時のモデル |
| `additional_model_ids` | `[]` | `model_id` のほかに許可する推論プロファイル |
| `availability_zone` | `ap-northeast-1a` | サブネットの AZ |
| `vpc_cidr` | `10.83.40.0/24` | VPC とサブネットの CIDR |
| `vpn_client_cidr` | `10.253.240.0/22` | VPN クライアントに割り当てる CIDR |
| `instance_type` | `t3.medium` | EC2 のインスタンスタイプ |
| `retention_days` | `30` | CloudWatch Logs の保存日数 |
| `smoke_test` | `true` | 初回起動時に疎通試験を行う |

`modules/deploy-role` の入力は `name`、`state_bucket`（state のバケット名）、`state_key`（state のキー）、`trusted_principal_arn`（既定は適用した IAM プリンシパル）です。

## 出力

| 出力 | 内容 |
|---|---|
| `workstations` | 利用者 ID ごとの `instance_id`・`private_ip`・`volume_id`・`ssh_user` |
| `vpn_endpoint_id` | Client VPN エンドポイントの ID |
| `bedrock_vpc_endpoint_id` | Bedrock Runtime の VPC エンドポイントの ID |
| `vpc_id`・`private_subnet_id` | VPC とサブネットの ID |
| `audit_bucket`・`cloudtrail_name` | 監査用 S3 と CloudTrail の名前 |
| `inference_profile` | 起動時のモデル（`model_id`） |

`modules/deploy-role` の出力は `deploy_role_arn` と `service_boundary_arn` です。

### 許可するモデル

`additional_model_ids` に推論プロファイル ID を並べると、`model_id` に加えてそのモデルも使えます。対象のアカウントで使える ID は `aws bedrock list-inference-profiles --region ap-northeast-1` で確かめられます。

```hcl
model_id             = "jp.anthropic.claude-haiku-5-5"
additional_model_ids = ["jp.anthropic.claude-sonnet-5-5"]
```

| 変更 | 計画される差分 |
|---|---|
| `additional_model_ids` だけ | IAM ロールと VPC エンドポイントのポリシーの更新 |
| `model_id` | 起動設定が変わるため、EC2 の作り直し（作業用 EBS は残る） |
| `users` の SSH 公開鍵 | 起動設定が変わるため、その利用者の EC2 の作り直し（作業用 EBS は残る） |

利用者は許可されたモデルを `--model` で選べます。

```bash
cd ~/workspace
claude --model jp.anthropic.claude-sonnet-5-5
```

## 利用者の追加と接続

1. 本人の Ed25519 の SSH 公開鍵を受け取り、`users` に利用者 ID と公開鍵を追加します。
2. `terraform -chdir=examples/complete plan` で、その利用者の EC2・作業用 EBS・IAM ロールが追加されることを確かめて適用します。
3. EC2 の初回起動が終わってから、`.\scripts\New-VpnIdentity.ps1 -UserId <利用者ID>`、`.\scripts\Export-ClientVpn.ps1 -UserId <利用者ID>`、`.\scripts\Test-Workspace.ps1 -UserId <利用者ID> -HostKeyOnly` を実行します。
4. 次の 2 つのファイルを、安全な経路で本人に渡します。

   | ファイル | 内容 |
   |---|---|
   | `.local/<利用者ID>.ovpn` | VPN の設定。クライアントの秘密鍵が入っている |
   | `.local/known-hosts-<利用者ID>` | EC2 の SSH ホスト鍵。EC2 のコンソール出力から取り出したもの |

5. 利用者は [AWS VPN Client](https://aws.amazon.com/vpn/client-vpn-download/) で **Add profile** から `.ovpn` を読み込み、**Connect** を押します。
6. 出力 `workstations` の本人のプライベート IP に、渡された `known-hosts` を指定してログインし、`cd ~/workspace` と `claude` を実行します。

   ```bash
   ssh -i <SSH秘密鍵> -o UserKnownHostsFile=<known-hosts-利用者ID> -o StrictHostKeyChecking=yes claude@<プライベートIP>
   ```

EC2 を作り直すとホスト鍵が変わるため、手順 3 の `Test-Workspace.ps1 -HostKeyOnly` で作り直して渡します。ソースは VPN 越しに `scp`・`sftp` で持ち込みます。

### 証明書の更新

| 対象 | 期限 | 手順 |
|---|---|---|
| クライアント証明書 | 90 日 | `.\scripts\New-VpnIdentity.ps1 -UserId <利用者ID> -Renew` のあと `Export-ClientVpn.ps1` で `.ovpn` を作り直して本人に渡す。古い証明書は期限まで有効。紛失や漏えいの場合は、先に下の失効を行ってから発行し直す |
| CA | 5 年 | 更新の手順はない。期限前に `.local/pki/` を退避し、手順 2 で CA とサーバー証明書を作り直す。新しい ARN を `vpn_server_certificate_arn` に反映して適用し、全員の証明書を発行し直して `.ovpn` を再配布する |
| 失効リスト | 5 年 | `Revoke-VpnIdentity.ps1` が実行のたびに `.local/pki/crl.pem` を作り直して取り込む。期限前に失効の予定がなければ、`.local/pki/` で `openssl ca -config openssl.cnf -gencrl -out crl.pem` を実行して取り込み直す |
| サーバー証明書 | 365 日 | `.\scripts\New-VpnIdentity.ps1 -UserId <利用者ID> -RenewServer` で再発行し、ACM の同じ ARN に再インポートする。Terraform の変更と `.ovpn` の再配布は要らない |

失効リストは Terraform の管理外で、スクリプトが取り込みます。Client VPN エンドポイントを作り直したとき（`vpn_client_cidr` の変更など）は、失効を行ったことがあれば取り込み直します。

```powershell
aws ec2 import-client-vpn-client-certificate-revocation-list --client-vpn-endpoint-id <vpn_endpoint_id> --certificate-revocation-list fileb://.local/pki/crl.pem --region ap-northeast-1
```

### OS と道具の更新

`image/install.sh` は OS を更新したうえで入れるため、手順 3 をやり直して新しい AMI を作り（ビルド用のリソースを作り直すと、`Complete-Image.ps1` が新しい AMI を作って `.local/ami-id.txt` を上書きします）、`workstation_ami` を新しい ID に変えて適用します。EC2 が作り直され、作業用 EBS は残ります。言語処理系などを足す場合は、`image/install.sh` の `extra_packages` に apt のパッケージ名を書いてから AMI を作り直します。

### 利用の停止

以下の `terraform` コマンドは `examples/complete` で適用している場合の例です。自分の構成から呼んでいる場合は、そのフォルダで実行し、`module.workstations` を自分の module 名に置き換えます。

| 作業 | 方法 |
|---|---|
| VPN の遮断 | `.\scripts\Revoke-VpnIdentity.ps1 -UserId <利用者ID>`。その利用者の有効な証明書をすべて（更新前のものを含む）CA で失効させ、失効リストを Client VPN に取り込み、その利用者の接続中のセッションを切る。ローカルの証明書・`.ovpn` も消す |
| 端末の紛失・漏えい | VPN の遮断に加えて、`users` のその利用者の SSH 公開鍵を新しい鍵に替えて適用する。起動設定が変わるため EC2 が作り直され、作業用 EBS は残る |
| EC2 の削除 | 作業用 EBS に削除保護があるため、`users` から外すだけでは適用できない。先に `terraform -chdir=examples/complete state rm 'module.workstations.aws_ebs_volume.workspace["<利用者ID>"]'` で EBS を管理から外してから適用する。EBS が要らなければ、その後に AWS で削除する |

## 検証

| 試験 | 方法 | 結果 |
|---|---|---|
| 初回起動時の試験（`smoke_test = true`） | `aws ec2 get-console-output --latest --instance-id <EC2 ID> --region ap-northeast-1` | `WORKSTATION_READY` と `SMOKE_` で始まる行 |
| VPN と SSH の疎通 | 手順 5 | `VPN_TUNNEL=PASS` と `SSH_AND_WORKSPACE_MOUNT=PASS` |

日本語版の Windows では、AWS CLI がコンソール出力の文字で止まることがあるため、先に `$env:AWS_CLI_OUTPUT_ENCODING = 'UTF-8'` を設定します（スクリプトは設定済み）。

初回起動時の試験では、Bedrock のプライベート DNS、許可していない DNS とパブリック IP への HTTPS が遮断されること、Bedrock の推論と Claude Code CLI の動作を確かめます。推論には固定の短いメッセージだけを送ります。

VPN と SSH の疎通試験は、コンテナの中から OpenVPN で接続するため、手元の Windows のルーティングを変えません。

## 撤去

1. 作業データと監査ログを残すかどうかを決めます。
2. CloudTrail のログ記録を止め、監査用バケットを（すべてのバージョンを含めて）空にします。記録を止めた後もログが数分遅れて届くため、時間をおいてから空にします。デプロイ用ロールにはオブジェクトを削除する権限がないため、管理者のプロファイルで行います。
3. 作業用 EBS をすべて `terraform -chdir=examples/complete state rm 'module.workstations.aws_ebs_volume.workspace'` で管理から外し、`terraform -chdir=examples/complete plan -destroy` で削除計画を確かめて適用します。
4. 作業用 EBS、ACM の証明書、AMI とスナップショットを AWS で削除します。
5. `terraform -chdir=examples/bootstrap destroy` でデプロイ用ロールと権限境界を削除します。

## Issue と PR

Issue と PR は受け付けますが、対応するかどうかと時期は約束しません。脆弱性は [SECURITY.md](SECURITY.md) の方法で報告してください。

## ライセンス

[Apache License 2.0](LICENSE)

## 参照

- [AWS Client VPN の相互認証](https://docs.aws.amazon.com/vpn/latest/clientvpn-admin/mutual.html)
- [Amazon Bedrock と AWS PrivateLink](https://docs.aws.amazon.com/bedrock/latest/userguide/vpc-interface-endpoints.html)
- [Claude Code on Amazon Bedrock](https://code.claude.com/docs/en/amazon-bedrock)
- [Terraform S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)
