#!/usr/bin/env bash
# Ubuntu 24.04: downgrade do Agent 2 e plugins instalados para 6.0 LTS.
# Uso: sudo bash downgrade-agent-zabbix.sh
set -Eeuo pipefail
export LC_ALL=C
export DEBIAN_FRONTEND=noninteractive
umask 077

die() { echo "ERRO: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "Execute: sudo bash $0"
source /etc/os-release
[[ "$ID" == ubuntu && "$VERSION_ID" == 24.04 ]] || die "Exige Ubuntu 24.04."
[[ -f /etc/zabbix/zabbix_agent2.conf ]] || die "Configuracao padrao nao encontrada."
current=$(dpkg-query -W -f='${Version}' zabbix-agent2 2>/dev/null) || die "Agent 2 nao instalado via dpkg."
[[ "$current" =~ ^([0-9]+:)?(7\.|6\.4\.|6\.0\.) ]] || die "Versao inesperada: $current"

backup=$(mktemp -d /var/backups/zabbix-agent2-XXXXXXXX)
cp -a /etc/zabbix "$backup/"
cp -a /etc/apt "$backup/"
dpkg-query -W > "$backup/pacotes.txt"
apt-mark showhold > "$backup/holds.txt"
echo "Versao atual: $current"
echo "Backup protegido: $backup"

tmp=$(mktemp -d)
restore_needed=0
cleanup() {
    result=$?
    trap - EXIT
    if (( restore_needed )); then
        cp -a "$backup/zabbix/." /etc/zabbix/ || result=1
        echo "Configuracao original reposta. Verifique os pacotes antes de iniciar o servico."
    fi
    rm -rf -- "$tmp"
    if (( result != 0 )); then
        echo "Operacao interrompida. Backup: $backup" >&2
        echo "Nao foi realizado rollback automatico dos pacotes." >&2
    fi
    exit "$result"
}
trap cleanup EXIT

apt-get update
apt-get install -y --no-remove curl gnupg ca-certificates
curl --fail --silent --show-error --location \
    https://repo.zabbix.com/zabbix-official-repo.key -o "$tmp/key"
gpg --batch --yes --dearmor --output "$tmp/key.gpg" "$tmp/key"
install -m 644 "$tmp/key.gpg" /usr/share/keyrings/zabbix-agent2-60.gpg

cat > /etc/apt/sources.list.d/zabbix-agent2-60.list <<'EOF'
deb [signed-by=/usr/share/keyrings/zabbix-agent2-60.gpg] https://repo.zabbix.com/zabbix/6.0/ubuntu noble main
EOF
chmod 644 /etc/apt/sources.list.d/zabbix-agent2-60.list

# Preferencia criada pelo script anterior desta conversa.
if [[ -f /etc/apt/preferences.d/zabbix-agent2-64 ]]; then
    mv /etc/apt/preferences.d/zabbix-agent2-64 "$backup/"
fi
cat > /etc/apt/preferences.d/zabbix-agent2-60 <<'EOF'
Package: zabbix-agent2 zabbix-agent2-plugin-*
Pin: version *6.0.*
Pin-Priority: 1001
EOF
chmod 644 /etc/apt/preferences.d/zabbix-agent2-60
apt-get update

# Consulta explicita: inclui todos os plugins instalados, mesmo que estejam
# em outra serie ou bloqueados com apt-mark hold.
dpkg-query -W -f='${binary:Package} ${Version} ${db:Status-Status}\n' \
    'zabbix-agent2*' > "$tmp/inventory"
cat "$tmp/inventory"
mapfile -t packages < <(
    awk '$3 == "installed" &&
        ($1 ~ /^zabbix-agent2(:[^ ]+)?$/ ||
         $1 ~ /^zabbix-agent2-plugin-/) {print $1}' "$tmp/inventory"
)
(( ${#packages[@]} > 0 )) || die "Nenhum pacote instalado identificado."

targets=()
for package in "${packages[@]}"; do
    # Compara versoes pelo dpkg, incluindo epoch e revisao Debian.
    apt-cache madison "$package" > "$tmp/versions"
    version=''
    while read -r candidate; do
        if [[ -z "$version" ]] || dpkg --compare-versions "$candidate" gt "$version"; then
            version=$candidate
        fi
    done < <(awk '$3 ~ /^([0-9]+:)?6[.]0[.]/ {print $3}' "$tmp/versions")
    [[ -n "$version" ]] || die "Sem pacote 6.0 para $package; servico nao interrompido."
    targets+=("$package=$version")
done

options=(-y --reinstall --no-remove --allow-downgrades --allow-change-held-packages
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
printf 'Pacote selecionado: %s\n' "${targets[@]}"
apt-get --simulate "${options[@]}" install "${targets[@]}"
apt-get --download-only "${options[@]}" install "${targets[@]}"

systemctl stop zabbix-agent2
restore_needed=1
apt-get "${options[@]}" install "${targets[@]}"

# Preserva conf, includes e PSK existentes, com permissoes e proprietarios.
cp -a "$backup/zabbix/." /etc/zabbix/
restore_needed=0

# Nao declara sucesso nem inicia com plugins de outra serie.
# Confere a versao exata solicitada de cada pacote.
for target in "${targets[@]}"; do
    package=${target%%=*}
    expected=${target#*=}
    actual=$(dpkg-query -W -f='${Version}' "$package")
    state=$(dpkg-query -W -f='${db:Status-Status}' "$package")
    [[ "$state" == installed && "$actual" == "$expected" ]] ||
        die "$package nao ficou na versao esperada: $actual ($state), esperado $expected."
done

# Redescobre os plugins apos a transacao para detectar pacotes adicionais.
dpkg-query -W -f='${binary:Package} ${Version} ${db:Status-Status}\n' \
    'zabbix-agent2*' > "$tmp/installed"
while read -r package version state; do
    if [[ "$state" == installed && "$package" == zabbix-agent2-plugin-* ]]; then
        [[ "$version" =~ ^([0-9]+:)?6\.0\. ]] ||
            die "Plugin incompativel ainda instalado: $package $version"
    fi
done < "$tmp/installed"
cat "$tmp/installed"
apt-mark hold "${packages[@]}"

if ! systemctl restart zabbix-agent2; then
    journalctl -u zabbix-agent2 -n 50 --no-pager
    die "Falha ao reiniciar; verifique parametros do conf incompativeis com 6.0."
fi
sleep 5
if ! systemctl is-active --quiet zabbix-agent2; then
    journalctl -u zabbix-agent2 -n 50 --no-pager
    die "O servico parou apos iniciar."
fi
zabbix_agent2 -V
echo "Concluido: Agent 2 6.0.x, configuracao preservada e servico ativo."
echo "Atualizacoes destes pacotes bloqueadas com apt-mark hold."
echo "Confirme a chegada dos dados pelo proxy. Backup: $backup"
