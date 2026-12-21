#!/bin/sh
# README の手順は sh（Ubuntu では dash）で実行するため、POSIX sh の範囲で書く
set -o errexit
set -o nounset
set -o noclobber
# ダウンロードが途中で切れても一部だけが実行されないように、本体全体を { } で囲む
# sh は閉じ括弧まで読み終えるまで中のコマンドを実行しないため、コマンドは括弧の中に書く
{

# インストールする Kubernetes のマイナー版。pkgs.k8s.io はマイナー版ごとにリポジトリが分かれている
# Renovate（.github/renovate.json）がこの行を「変数=値」の形で読んで更新するため、クォートを付けるなど書き方を変えない
KUBERNETES_VERSION=v1.38
KUBERNETES_APT_KEYRING=/etc/apt/keyrings/kubernetes-apt-keyring.gpg
KUBERNETES_APT_SOURCE=/etc/apt/sources.list.d/kubernetes.list
# 実行する時期によって結果が変わらないように、flannel の版を固定する
# Renovate（.github/renovate.json）がこの行を「変数=値」の形で読んで更新するため、クォートを付けるなど書き方を変えない
FLANNEL_VERSION=v0.28.11
# 旧版のスクリプトは、廃止された apt.kubernetes.io のリポジトリをこのファイルに追加していた
LEGACY_KUBERNETES_APT_SOURCE=/etc/apt/sources.list.d/kube.list

# 構築済みのマシンで進むと稼働中の kubelet などが更新されうるため、何も変更しないうちに終了する
if [ -e /etc/kubernetes/admin.conf ] || [ -e /etc/kubernetes/kubelet.conf ]; then
  echo 'Kubernetes is already set up on this machine.' >&2
  echo 'To build it again, run "sudo kubeadm reset" first. This destroys the current cluster.' >&2
  exit 1
fi

# kubelet は 1.35 以降、cgroup v1 のホストでは既定で起動しない。ホストの設定を変える前に終了する
if [ "$(stat -fc %T /sys/fs/cgroup/)" != 'cgroup2fs' ]; then
  echo 'This script requires cgroup v2. Kubernetes 1.35 and later do not start the kubelet on cgroup v1 by default.' >&2
  echo 'Ubuntu 21.10 and later use cgroup v2 by default.' >&2
  exit 1
fi

# apt-get install はダウングレードしないため、KUBERNETES_VERSION より新しいマイナー版が導入されていると、hold の有無にかかわらずその版のまま構築が進む
# 何も変更しないうちに終了する。ダウングレードはホストの状態によって影響が変わるため、自動では実行しない
# dpkg-query の失敗を「導入されていない」と扱わないように、パッケージ名を指定せず全件を代入で取得して errexit で停止させる
# 削除後に設定ファイルだけが残るパッケージ（config-files）は、導入されていないものとして扱う
# kubectl は control plane より 1 マイナー新しい版まで使え、別の版番号を振る配布元もあるため、検査しない
DPKG_PACKAGES="$(dpkg-query -W -f='${db:Status-Status} ${Package} ${Version}\n')"
NEWER_PACKAGES="$(printf '%s\n' "${DPKG_PACKAGES}" \
  | awk '$1 != "not-installed" && $1 != "config-files" && $2 ~ /^(kubeadm|kubelet)$/ { print $2, $3 }' \
  | while read -r PACKAGE VERSION; do
    if dpkg --compare-versions "$(printf '%s\n' "${VERSION}" | cut -d. -f1,2)" gt "${KUBERNETES_VERSION#v}"; then
      echo "${PACKAGE} ${VERSION}"
    fi
  done)"
if [ -n "${NEWER_PACKAGES}" ]; then
  echo "This script installs ${KUBERNETES_VERSION}, but newer packages are installed:" >&2
  echo "${NEWER_PACKAGES}" >&2
  echo 'Run "sudo apt-get remove --allow-change-held-packages kubeadm kubelet kubectl" and run this script again.' >&2
  exit 1
fi

# 3 つとも hold 済みだと後の導入を飛ばすため、hold された kubeadm の版が KUBERNETES_VERSION と違えば、旧版で構築しないように何も変更しないうちに終了する
if [ "$(apt-mark showhold kubeadm kubelet kubectl | wc -l)" -eq 3 ]; then
  INSTALLED_KUBEADM_VERSION="$(dpkg-query -W -f='${Version}' kubeadm)"
  case "${INSTALLED_KUBEADM_VERSION}" in
    "${KUBERNETES_VERSION#v}".*) ;;
    *)
      echo "kubeadm ${INSTALLED_KUBEADM_VERSION} is held, but this script installs ${KUBERNETES_VERSION}." >&2
      echo 'Run "sudo apt-mark unhold kubeadm kubelet kubectl" and run this script again.' >&2
      exit 1
      ;;
  esac
fi

# 廃止されたリポジトリが残っていると apt-get update が毎回失敗するため、最初に取り除く
if grep -qs 'apt.kubernetes.io' "${LEGACY_KUBERNETES_APT_SOURCE}"; then
  sudo rm -f "${LEGACY_KUBERNETES_APT_SOURCE}"
fi

# Install Docker
sudo apt-get update -y
sudo apt-get install -y docker.io
sudo systemctl enable docker.service

# user settings
sudo gpasswd -a "${USER}" docker

# kubeadm と flannel が必要とするカーネルモジュールと sysctl の設定
printf '%s\n' overlay br_netfilter \
  | sudo tee /etc/modules-load.d/k8s.conf
sudo modprobe overlay
sudo modprobe br_netfilter
printf '%s\n' \
  'net.bridge.bridge-nf-call-iptables = 1' \
  'net.bridge.bridge-nf-call-ip6tables = 1' \
  'net.ipv4.ip_forward = 1' \
  | sudo tee /etc/sysctl.d/k8s.conf
sudo sysctl -p /etc/sysctl.d/k8s.conf

# Install kubeadm
sudo apt-get install -y ca-certificates curl gpg
# kubeadm などの導入を終える前に失敗したら、今回追加したリポジトリを取り除いて apt-get update が通る状態に戻す
# 以前からあるリポジトリの定義は残す
if [ ! -e "${KUBERNETES_APT_SOURCE}" ]; then
  trap 'sudo rm -f "${KUBERNETES_APT_SOURCE}"' EXIT
fi
trap 'exit 1' HUP INT TERM
sudo mkdir -p -m 755 /etc/apt/keyrings
# gpg は入力が鍵でなくても出力先を空にするため、取得と変換の両方に成功してから keyring を置き換える
KUBERNETES_APT_KEY="$(curl -fsSL "https://pkgs.k8s.io/core:/stable:/${KUBERNETES_VERSION}/deb/Release.key")"
printf '%s\n' "${KUBERNETES_APT_KEY}" \
  | sudo gpg --batch --yes --dearmor -o "${KUBERNETES_APT_KEYRING}.new"
# umask が厳しくても apt が keyring とリポジトリの定義を読めるように、権限を 644 にする
sudo chmod 644 "${KUBERNETES_APT_KEYRING}.new"
sudo mv -f "${KUBERNETES_APT_KEYRING}.new" "${KUBERNETES_APT_KEYRING}"
echo "deb [signed-by=${KUBERNETES_APT_KEYRING}] https://pkgs.k8s.io/core:/stable:/${KUBERNETES_VERSION}/deb/ /" \
  | sudo tee "${KUBERNETES_APT_SOURCE}"
sudo chmod 644 "${KUBERNETES_APT_SOURCE}"
sudo apt-get update -y
# 3 つとも hold 済みなら導入を飛ばす。新しいパッチ版があると apt-get install は hold の変更を拒んで失敗する
if [ "$(apt-mark showhold kubeadm kubelet kubectl | wc -l)" -ne 3 ]; then
  sudo apt-get install -y kubeadm kubelet kubectl
  sudo apt-mark hold kubeadm kubelet kubectl
fi
trap - EXIT HUP INT TERM

# Initialize Kubernetes Cluster
# swap が有効だと kubelet が起動しないため、再起動後も無効のままになるよう /etc/fstab の swap の行に noauto を足す
# 行をコメントアウトして swap の記載が無くなると、systemd が GPT の swap パーティションを自動で有効にする
# （元のファイルは /etc/fstab.bak に残す）
sudo swapoff -a
SWAP_ENTRY_PREFIX='^[[:space:]]*[^#[:space:]][^[:space:]]*[[:space:]]+[^[:space:]]+[[:space:]]+swap'
SWAP_ENTRY_PATTERN="${SWAP_ENTRY_PREFIX}([[:space:]]|\$)"
NOAUTO_SWAP_ENTRY_PATTERN="${SWAP_ENTRY_PREFIX}[[:space:]]+([^[:space:]]*,)?noauto(,|[[:space:]]|\$)"
# sed -i.bak は置換する行が無くてもバックアップを上書きするため、対象の行があるときだけ実行する
if grep -E "${SWAP_ENTRY_PATTERN}" /etc/fstab | grep -Eqv "${NOAUTO_SWAP_ENTRY_PATTERN}"; then
  # options 列があれば末尾に ,noauto を足し、無ければ noauto を options 列として足す
  sudo sed -E -i.bak "/${SWAP_ENTRY_PATTERN}/{
    /${NOAUTO_SWAP_ENTRY_PATTERN}/!{
      s/${SWAP_ENTRY_PREFIX}[[:space:]]+[^[:space:]]+/&,noauto/
      t
      s/[[:space:]]*\$/ noauto/
    }
  }" /etc/fstab
fi

sudo kubeadm init \
  --pod-network-cidr=10.244.0.0/16

mkdir -p "$HOME/.kube"
# 別のクラスタの接続設定が失われないように、既存の kubeconfig は上書きの前に退避する
# シンボリックリンクはリンクのまま移し、リンク先は書き換えない
# 退避先は mktemp で作るため、再実行しても以前の退避ファイルは残る
# 実行ユーザーが $HOME/.kube を検索できなくても見落とさないように、存在は sudo で調べる
# sudo の失敗を「config が無い」と扱わないように、if の条件ではなく代入で実行して errexit で停止させる
# 末尾の / は、$HOME/.kube がシンボリックリンクでも中を調べるために付ける
KUBECONFIG_FOUND="$(sudo find "$HOME/.kube/" -maxdepth 1 -name config)"
if [ -n "$KUBECONFIG_FOUND" ]; then
  KUBECONFIG_BACKUP="$(sudo mktemp "$HOME/.kube/config.bak.$(date +%Y%m%d%H%M%S).XXXXXX")"
  sudo mv -f "$HOME/.kube/config" "$KUBECONFIG_BACKUP"
  echo "The existing ${HOME}/.kube/config was saved as ${KUBECONFIG_BACKUP}"
fi
sudo cp -f /etc/kubernetes/admin.conf "$HOME/.kube/config"
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"

# 環境変数 KUBECONFIG が別のファイルを指していても、以降の kubectl が作成したクラスタを操作するように固定する
export KUBECONFIG="$HOME/.kube/config"

# Install flannel resource
kubectl apply -f "https://github.com/flannel-io/flannel/releases/download/${FLANNEL_VERSION}/kube-flannel.yml"

# Turn "standalone" on
kubectl taint nodes \
  --all node-role.kubernetes.io/control-plane-

# Trun "service" on
sudo systemctl enable kubelet.service
}
