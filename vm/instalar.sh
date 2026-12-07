#!/usr/bin/env bash
# =============================================================================
#   MINI HOSTINGER — instalador do servidor
#   Trabalho final de CIN8024 (UFSC, 2026.2) — hospedagem compartilhada simples
#
#   Em uma VM Ubuntu/Debian, este script:
#     1. instala nginx, PHP-FPM, MariaDB, Postfix, Dovecot e BIND9 (apt)
#     2. cria a autoridade certificadora (CA) do laboratório, usada no HTTPS
#     3. publica o painel do provedor (nginx + PHP)
#     4. prepara o banco de dados (MariaDB, ou o MySQL que já existir)
#     5. configura o e-mail (Postfix entrega em Maildir; Dovecot lê por IMAP/POP3)
#     6. configura o DNS (BIND9) com a zona do provedor (minihost.test)
#     7. configura o SFTP com chroot para os clientes (OpenSSH)
#     8. instala o comando "mh", que cria e remove clientes de hospedagem
#
#   Uso:       sudo bash instalar.sh
#   Opcional:  sudo MH_IP=150.162.x.x bash instalar.sh   (IP publicado no DNS)
#   Pode ser executado de novo sem problema (é idempotente).
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 TZ=${TZ:-America/Sao_Paulo}

if [[ $EUID -ne 0 ]]; then
    echo "Este instalador precisa de root. Use:  sudo bash $0" >&2
    exit 1
fi

DIR_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG=/var/log/mini-hostinger-instalacao.log
exec > >(tee -a "$LOG") 2>&1

VERDE=$'\e[32m'; VERMELHO=$'\e[31m'; AMARELO=$'\e[33m'; CIANO=$'\e[36m'
NEGRITO=$'\e[1m'; RESET=$'\e[0m'
etapa() { printf '\n%s==> %s%s\n' "$CIANO$NEGRITO" "$*" "$RESET"; }
ok()    { printf '  %s✔%s %s\n' "$VERDE" "$RESET" "$*"; }
aviso() { printf '  %s!%s %s\n' "$AMARELO" "$RESET" "$*"; }
erro()  { printf '  %s✘ %s%s\n' "$VERMELHO" "$*" "$RESET" >&2; }
falha() { erro "$*"; exit 1; }
trap 'erro "Falhou na linha $LINENO: $BASH_COMMAND   (log completo: $LOG)"' ERR

servico_existe() { systemctl cat "$1.service" >/dev/null 2>&1; }
recarregar()     { systemctl reload "$1" >/dev/null 2>&1 || systemctl restart "$1"; }
detectar_ip() {
    local ip
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") {print $(i + 1); exit}}' || true)
    if [[ -z $ip ]]; then
        ip=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
    fi
    printf '%s\n' "${ip:-127.0.0.1}"
}
l6() { if [[ $IPV6 == 1 ]]; then printf '    listen [::]:%s;' "$1"; fi; }

printf '%s\n' "${NEGRITO}Mini Hostinger — instalação do servidor ($(date '+%d/%m/%Y %H:%M'))${RESET}"

# -----------------------------------------------------------------------------
etapa "[1/9] Verificando o sistema"
# -----------------------------------------------------------------------------
# shellcheck disable=SC1091
. /etc/os-release
if [[ ${ID:-} != ubuntu && ${ID:-} != debian && ${ID_LIKE:-} != *debian* ]]; then
    falha "Instalador feito para Ubuntu/Debian (encontrado: ${PRETTY_NAME:-desconhecido})."
fi
ok "Sistema: ${PRETTY_NAME:-?}"
for f in mh painel/index.php; do
    [[ -f $DIR_SCRIPT/$f ]] || falha "Arquivo '$f' não encontrado ao lado do instalador ($DIR_SCRIPT)."
done

MH_ETC=/etc/mini-hostinger
IP_INFORMADO=${MH_IP:-}
if [[ -f $MH_ETC/mh.conf ]]; then
    # shellcheck disable=SC1091
    . "$MH_ETC/mh.conf"
fi
MH_DOMINIO=${MH_DOMINIO:-minihost.test}
MH_IP=${IP_INFORMADO:-${MH_IP:-$(detectar_ip)}}
FQDN=$(hostname -f 2>/dev/null || true)
if [[ -z $FQDN ]]; then FQDN=$(hostname); fi
ok "Máquina: $FQDN — IP que irá para o DNS dos clientes: $MH_IP"

# -----------------------------------------------------------------------------
etapa "[2/9] Instalando pacotes com o apt (pode levar alguns minutos)"
# -----------------------------------------------------------------------------
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1
APT=(apt-get -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# se o Apache estiver rodando, ele ocupa a porta 80 que o nginx precisa
if systemctl is-active --quiet apache2 2>/dev/null; then
    aviso "Apache2 ativo na porta 80 — desativando (o Mini Hostinger usa o nginx)."
    systemctl disable --now apache2 >/dev/null 2>&1 || true
fi

# respostas automáticas para o instalador do Postfix (tipo "Internet Site")
debconf-set-selections <<EOF
postfix postfix/main_mailer_type select Internet Site
postfix postfix/mailname string $FQDN
EOF

PACOTES=(nginx
         php-fpm php-mysql php-curl php-gd php-xml php-mbstring php-zip php-intl
         postfix mailutils dovecot-imapd dovecot-pop3d
         bind9 bind9-utils
         openssl ca-certificates curl rsyslog)
# banco de dados: reaproveita o MySQL/MariaDB das aulas, se já existir
if [[ -x /usr/sbin/mysqld || -x /usr/sbin/mariadbd ]]; then
    ok "Servidor MySQL/MariaDB já instalado — será reaproveitado"
else
    PACOTES+=(mariadb-server)
fi
apt-get update -q
if apt-cache show bind9-dnsutils >/dev/null 2>&1; then PACOTES+=(bind9-dnsutils); else PACOTES+=(dnsutils); fi
"${APT[@]}" install "${PACOTES[@]}"
ok "Pacotes instalados"

# -----------------------------------------------------------------------------
etapa "[3/9] Detectando versões e nomes dos serviços"
# -----------------------------------------------------------------------------
PHPV=""
for v in $(ls /etc/php 2>/dev/null | sort -rV); do
    if [[ -x /usr/sbin/php-fpm$v ]]; then PHPV=$v; break; fi
done
[[ -n $PHPV ]] || falha "PHP-FPM não encontrado depois da instalação."
PHP_SVC=php$PHPV-fpm
if servico_existe mariadb; then DB_SVC=mariadb; else DB_SVC=mysql; fi
if servico_existe named;   then DNS_SVC=named;  else DNS_SVC=bind9; fi
if servico_existe ssh;     then SSH_SVC=ssh;    else SSH_SVC=sshd;  fi
if [[ -e /proc/net/if_inet6 ]]; then IPV6=1; else IPV6=0; fi
ok "PHP $PHPV ($PHP_SVC) · banco: $DB_SVC · DNS: $DNS_SVC · SSH: $SSH_SVC · IPv6: $IPV6"

# -----------------------------------------------------------------------------
etapa "[4/9] Estrutura do Mini Hostinger e autoridade certificadora (CA)"
# -----------------------------------------------------------------------------
install -d -m 755 "$MH_ETC" /var/lib/mini-hostinger /var/www/mini-hostinger /var/cache/mini-hostinger
install -d -m 700 "$MH_ETC/clientes" "$MH_ETC/ca" "$MH_ETC/ssl" "$MH_ETC/backup-config" /var/backups/mini-hostinger
getent group mh-clientes >/dev/null || groupadd mh-clientes
ok "Grupo Linux 'mh-clientes' (todos os clientes de hospedagem)"

cat > "$MH_ETC/mh.conf" <<EOF
# Mini Hostinger — configuração gerada pelo instalador em $(date '+%d/%m/%Y %H:%M')
# (se o IP visto pelos clientes for outro, ajuste MH_IP e rode o instalador de novo)
MH_IP="$MH_IP"
MH_DOMINIO="$MH_DOMINIO"
MH_FQDN="$FQDN"
MH_PHP="$PHPV"
MH_PHP_SVC="$PHP_SVC"
MH_DB_SVC="$DB_SVC"
MH_DNS_SVC="$DNS_SVC"
MH_SSH_SVC="$SSH_SVC"
MH_IPV6="$IPV6"
EOF
chmod 644 "$MH_ETC/mh.conf"
ok "Configuração: $MH_ETC/mh.conf"

# comando de gerenciamento (sed remove CR caso o arquivo tenha vindo do Windows)
sed 's/\r$//' "$DIR_SCRIPT/mh" > /usr/local/sbin/mh
chmod 755 /usr/local/sbin/mh
ok "Comando instalado: /usr/local/sbin/mh  (ajuda: sudo mh ajuda)"

CA=$MH_ETC/ca
if [[ ! -s $CA/ca.crt || ! -s $CA/ca.key ]]; then
    cat > "$CA/ca.cnf" <<'EOF'
# Mini Hostinger — configuração da CA do laboratório
[ req ]
distinguished_name = dn
prompt             = no
x509_extensions    = v3_ca

[ dn ]
CN = Mini Hostinger CA (laboratorio)
O  = Mini Hostinger - trabalho academico CIN8024 UFSC

[ v3_ca ]
basicConstraints     = critical, CA:TRUE, pathlen:0
keyUsage             = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
# seguranca extra: esta CA so consegue emitir certificados para dominios .test
nameConstraints      = critical, permitted;DNS:test
EOF
    openssl req -x509 -new -nodes -newkey rsa:2048 -sha256 -days 825 \
        -config "$CA/ca.cnf" -keyout "$CA/ca.key" -out "$CA/ca.crt" >>"$LOG" 2>&1
    chmod 600 "$CA/ca.key"
    chmod 644 "$CA/ca.crt"
    ok "CA criada: $CA/ca.crt (válida por 825 dias, restrita a *.test)"
else
    ok "CA já existia — mantida: $CA/ca.crt"
fi
install -m 644 "$CA/ca.crt" /usr/local/share/ca-certificates/mini-hostinger-ca.crt
update-ca-certificates >/dev/null 2>&1 || aviso "update-ca-certificates retornou erro (não é crítico)"
install -m 644 "$CA/ca.crt" /var/www/mini-hostinger/mini-hostinger-ca.crt
ok "CA confiável também dentro da VM (curl valida os sites sem -k)"

# -----------------------------------------------------------------------------
etapa "[5/9] Servidor web: nginx + PHP-FPM e painel do provedor"
# -----------------------------------------------------------------------------
# ajustes globais (só entram se ainda não estiverem no nginx.conf)
{
    echo "# Mini Hostinger — ajustes globais do nginx"
    if ! grep -Rqs --exclude=mini-hostinger.conf -E '^\s*server_tokens\s' /etc/nginx/nginx.conf /etc/nginx/conf.d; then
        echo "server_tokens off;                  # não divulga a versão do nginx"
    fi
    if ! grep -Rqs --exclude=mini-hostinger.conf -E '^\s*server_names_hash_bucket_size\s' /etc/nginx/nginx.conf /etc/nginx/conf.d; then
        echo "server_names_hash_bucket_size 128;  # aceita nomes de domínio longos"
    fi
} > /etc/nginx/conf.d/mini-hostinger.conf

# pool PHP-FPM do painel (roda como www-data)
cat > "/etc/php/$PHPV/fpm/pool.d/mh-painel.conf" <<'EOF'
; Mini Hostinger — pool PHP-FPM do painel do provedor
[mh-painel]
user = www-data
group = www-data
listen = /run/php/mh-painel.sock
listen.owner = www-data
listen.group = www-data
listen.mode = 0660
pm = ondemand
pm.max_children = 3
pm.process_idle_timeout = 30s
EOF
if ! "php-fpm$PHPV" -t >>"$LOG" 2>&1; then
    falha "Configuração do PHP-FPM inválida (veja $LOG)."
fi
systemctl enable "$PHP_SVC" >/dev/null 2>&1 || true
systemctl restart "$PHP_SVC"
ok "PHP-FPM $PHPV ativo (pool do painel: /run/php/mh-painel.sock)"

sed 's/\r$//' "$DIR_SCRIPT/painel/index.php" > /var/www/mini-hostinger/index.php
chmod 644 /var/www/mini-hostinger/index.php
mh _lista
mh _certificado "painel.$MH_DOMINIO"

NOMES_PAINEL="painel.$MH_DOMINIO $MH_DOMINIO www.$MH_DOMINIO $FQDN"
for nome_extra in "$(hostname)" "$MH_IP" $(hostname -I 2>/dev/null || true); do
    if [[ -n $nome_extra && $nome_extra != *:* && " $NOMES_PAINEL " != *" $nome_extra "* ]]; then
        NOMES_PAINEL+=" $nome_extra"
    fi
done

cat > /etc/nginx/sites-available/000-mini-hostinger-painel.conf <<EOF
# Mini Hostinger — painel do provedor (gerado pelo instalador)
server {
    listen 80;
$(l6 80)
    server_name $NOMES_PAINEL;
    root  /var/www/mini-hostinger;
    index index.php index.html;

    location / {
        try_files \$uri \$uri/ =404;
    }
    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/mh-painel.sock;
    }
}

server {
    listen 443 ssl;
$(l6 "443 ssl")
    server_name $NOMES_PAINEL;

    ssl_certificate     $MH_ETC/ssl/painel.$MH_DOMINIO.crt;
    ssl_certificate_key $MH_ETC/ssl/painel.$MH_DOMINIO.key;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_ciphers         HIGH:!aNULL:!MD5;

    root  /var/www/mini-hostinger;
    index index.php index.html;

    location / {
        try_files \$uri \$uri/ =404;
    }
    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/mh-painel.sock;
    }
}
EOF
ln -sf /etc/nginx/sites-available/000-mini-hostinger-painel.conf /etc/nginx/sites-enabled/000-mini-hostinger-painel.conf
if ! nginx -t >>"$LOG" 2>&1; then
    rm -f /etc/nginx/sites-enabled/000-mini-hostinger-painel.conf
    nginx -t 2>&1 | tail -n 5 >&2 || true
    falha "A configuração do nginx ficou inválida (mensagem acima). O painel foi desativado."
fi
systemctl enable nginx >/dev/null 2>&1 || true
recarregar nginx
ok "nginx ativo — painel: http://$MH_IP/  ou  http://painel.$MH_DOMINIO/"

# -----------------------------------------------------------------------------
etapa "[6/9] Banco de dados ($DB_SVC)"
# -----------------------------------------------------------------------------
systemctl enable "$DB_SVC" >/dev/null 2>&1 || true
systemctl start "$DB_SVC"
MYSQL_BIN=$(command -v mariadb || command -v mysql) || falha "Cliente mysql/mariadb não encontrado."
if ! "$MYSQL_BIN" -e "SELECT 1" >/dev/null 2>&1; then
    falha "Não consegui entrar no banco como root.
      Se você definiu uma senha para o root do MySQL nas aulas, crie o arquivo /root/.my.cnf:
          [client]
          user=root
          password=SUA_SENHA
      e rode o instalador novamente."
fi
"$MYSQL_BIN" -e "DROP DATABASE IF EXISTS test" >/dev/null 2>&1 || true
ok "Banco ativo — versão $("$MYSQL_BIN" -N -e 'SELECT VERSION()') (acesso só por localhost)"

# -----------------------------------------------------------------------------
etapa "[7/9] E-mail: Postfix (SMTP) + Dovecot (IMAP/POP3) no formato Maildir"
# -----------------------------------------------------------------------------
DB_TIPO=$(postconf -h default_database_type)
touch /etc/postfix/mh_dominios /etc/postfix/mh_virtual
if ! grep -q "^$MH_DOMINIO " /etc/postfix/mh_dominios; then
    printf '%s OK\n' "$MH_DOMINIO" >> /etc/postfix/mh_dominios
fi
if ! grep -q "^@$MH_DOMINIO " /etc/postfix/mh_virtual; then
    printf '# provedor\n@%s root@localhost\n' "$MH_DOMINIO" >> /etc/postfix/mh_virtual
fi
postmap "$DB_TIPO:/etc/postfix/mh_dominios"
postmap "$DB_TIPO:/etc/postfix/mh_virtual"
postconf -e "home_mailbox = Maildir/" \
            "mailbox_command =" \
            "virtual_alias_domains = $DB_TIPO:/etc/postfix/mh_dominios" \
            "virtual_alias_maps = $DB_TIPO:/etc/postfix/mh_virtual"
DESTINOS=$(postconf -h mydestination | tr ', ' '\n\n')
if ! grep -qx 'localhost' <<<"$DESTINOS"; then
    postconf -e "mydestination = $(postconf -h mydestination), localhost"
fi
postfix check >>"$LOG" 2>&1 || aviso "postfix check apontou avisos (veja $LOG)"
systemctl enable postfix >/dev/null 2>&1 || true
systemctl restart postfix
ok "Postfix: entrega local em ~/Maildir/ e domínios dos clientes em /etc/postfix/mh_virtual"

DOVECOT_VER=$(dovecot --version 2>/dev/null | awk '{print $1}' || true)
DOVE_CONF=/etc/dovecot/conf.d/99-mini-hostinger.conf
if [[ $DOVECOT_VER == 2.4* ]]; then
    cat > "$DOVE_CONF" <<'EOF'
# Mini Hostinger — caixas postais em Maildir, dentro do diretório de cada cliente
mail_driver = maildir
mail_path = ~/Maildir
mail_inbox_path = ~/Maildir
EOF
else
    cat > "$DOVE_CONF" <<'EOF'
# Mini Hostinger — caixas postais em Maildir, dentro do diretório de cada cliente
# (o Postfix entrega em ~/Maildir/ por causa do "home_mailbox = Maildir/")
mail_location = maildir:~/Maildir
EOF
fi
if ! doveconf -n >/dev/null 2>>"$LOG"; then
    rm -f "$DOVE_CONF"
    aviso "O Dovecot $DOVECOT_VER recusou a configuração de Maildir — mantido o padrão (veja $LOG)."
fi
systemctl enable dovecot >/dev/null 2>&1 || true
systemctl restart dovecot
ok "Dovecot ${DOVECOT_VER:-?}: IMAP (143/993) e POP3 (110/995), login com o usuário Linux do cliente"

# -----------------------------------------------------------------------------
etapa "[8/9] DNS: BIND9 com a zona do provedor ($MH_DOMINIO)"
# -----------------------------------------------------------------------------
install -d -m 2755 -o root -g bind /etc/bind/mini-hostinger
if [[ ! -f /etc/bind/mini-hostinger/zonas.conf ]]; then
    echo "// Zonas gerenciadas pelo Mini Hostinger (comando mh)" > /etc/bind/mini-hostinger/zonas.conf
fi
chown root:bind /etc/bind/mini-hostinger/zonas.conf
chmod 644 /etc/bind/mini-hostinger/zonas.conf
if ! grep -q 'mini-hostinger/zonas.conf' /etc/bind/named.conf.local; then
    printf '\n// Mini Hostinger\ninclude "/etc/bind/mini-hostinger/zonas.conf";\n' >> /etc/bind/named.conf.local
fi
if ! named-checkconf >>"$LOG" 2>&1; then
    falha "named-checkconf encontrou erro na configuração do BIND (veja $LOG)."
fi
systemctl enable "$DNS_SVC" >/dev/null 2>&1 || true
systemctl restart "$DNS_SVC"
mh _zona "$MH_DOMINIO" "ns1     IN  A    $MH_IP" "painel  IN  A    $MH_IP"
ok "DNS ativo — teste:  dig @127.0.0.1 painel.$MH_DOMINIO"

# -----------------------------------------------------------------------------
etapa "[9/9] Servidor de arquivos: SFTP com chroot para os clientes (OpenSSH)"
# -----------------------------------------------------------------------------
BLOCO_SFTP='# Mini Hostinger — clientes de hospedagem (grupo mh-clientes):
# apenas SFTP, presos (chroot) no próprio diretório, sem shell e sem túneis.
# O seu usuário administrador NÃO pertence a esse grupo e não é afetado.
Match Group mh-clientes
    ChrootDirectory %h
    ForceCommand internal-sftp -d /public_html
    PasswordAuthentication yes
    AllowTcpForwarding no
    X11Forwarding no
    PermitTunnel no'
SSHD_CFG=/etc/ssh/sshd_config
SSHD_DROPIN=/etc/ssh/sshd_config.d/60-mini-hostinger.conf
SSHD_BKP=$MH_ETC/backup-config/sshd_config.$(date +%Y%m%d%H%M%S)
cp -a "$SSHD_CFG" "$SSHD_BKP"
if grep -Eqs '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$SSHD_CFG"; then
    printf '%s\n' "$BLOCO_SFTP" > "$SSHD_DROPIN"
    DESFAZER=(rm -f "$SSHD_DROPIN")
    ok "Regras em $SSHD_DROPIN"
else
    if ! grep -q 'Mini Hostinger' "$SSHD_CFG"; then
        printf '\n%s\n' "$BLOCO_SFTP" >> "$SSHD_CFG"
    fi
    DESFAZER=(cp -a "$SSHD_BKP" "$SSHD_CFG")
    ok "Regras adicionadas ao final de $SSHD_CFG (backup: $SSHD_BKP)"
fi
if sshd -t >>"$LOG" 2>&1; then
    recarregar "$SSH_SVC"
    ok "SFTP com chroot ativo para o grupo mh-clientes"
else
    "${DESFAZER[@]}"
    aviso "O sshd recusou a configuração — alteração desfeita (seu acesso SSH continua igual). Veja $LOG."
fi

# -----------------------------------------------------------------------------
etapa "Instalação concluída"
# -----------------------------------------------------------------------------
mh status || true
cat <<EOF

${NEGRITO}Próximos passos:${RESET}
  1) Criar um cliente com WordPress:   sudo mh criar padaria padaria.test --wordpress
  2) Testar tudo desse cliente:        sudo mh testar padaria
  3) Listar os clientes:               sudo mh listar
  4) Painel do provedor:               http://$MH_IP/   (ou http://painel.$MH_DOMINIO/)
  5) Certificado da CA (opcional):     http://$MH_IP/mini-hostinger-ca.crt

Log desta instalação: $LOG
EOF
