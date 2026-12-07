#!/usr/bin/env bash
# =============================================================================
#   Mini Hostinger — roteiro da demonstração ao vivo (apresentação de 5 min)
#   Mostra cada comando e espera ENTER antes de executar (sem erro de digitação).
#
#   Uso:  bash demo.sh [nome] [dominio]        (padrão: oficina oficina.test)
#   Para repetir o ensaio:  sudo mh remover oficina --sim
# =============================================================================
NOME=${1:-oficina}
DOMINIO=${2:-oficina.test}

executar() {
    printf '\n\e[1;36m$ %s\e[0m   \e[90m[ENTER]\e[0m' "$*"
    read -r _
    "$@"
}

clear
printf '\e[1mMini Hostinger — hospedagem compartilhada em uma VM Linux\e[0m\n'
printf 'Um comando cria: usuário + SFTP, site HTTPS, PHP isolado, banco, DNS e e-mail.\n'

executar sudo mh status
executar sudo mh criar "$NOME" "$DOMINIO" --wordpress
executar sudo mh testar "$NOME"
executar dig +short @127.0.0.1 "$DOMINIO" MX
executar sudo mh emails "$NOME"
executar sudo mh listar

printf '\n\e[1mAgora no navegador:\e[0m  https://%s   ·   https://%s/teste.php   ·   http://painel.minihost.test\n\n' "$DOMINIO" "$DOMINIO"
