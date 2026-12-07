# Mini Hostinger

Trabalho final da disciplina **CIN8024 – Tópicos Especiais em Ciência de Dados I** (UFSC, 2026.2)

- **Aluno:** Mateus Nunes Oliveira
- **Professor:** Douglas Dyllon Jeronimo de Macedo
- **Data:** 7 de dezembro de 2026

O Mini Hostinger é um provedor de hospedagem compartilhada bem simplificado, que montei em uma VM Linux da UFSC usando só os serviços que estudamos no semestre. Com um único comando, cada cliente fictício recebe:

- usuário Linux com acesso SFTP, preso na própria pasta;
- site com HTTPS no nginx e, se quiser, WordPress já instalado;
- PHP-FPM em um pool só dele;
- banco de dados no MariaDB;
- zona DNS no BIND9;
- e-mail com Postfix e Dovecot (IMAP e POP3).

Os detalhes de arquitetura, segurança e testes estão no relatório técnico, `Relatorio_Mini_Hostinger_Mateus_Nunes.pdf`.

## O que tem neste pacote

| Caminho | O que é |
|---|---|
| `Relatorio_Mini_Hostinger_Mateus_Nunes.pdf` | Relatório técnico, com as 16 figuras |
| `vm/instalar.sh` | Instalador do servidor: nove etapas, pode ser executado de novo sem estragar o que já existe |
| `vm/mh` | Comando de gestão dos clientes; o instalador copia para `/usr/local/sbin/mh` |
| `vm/painel/index.php` | Painel do provedor, somente leitura, em `painel.minihost.test` |
| `vm/demo.sh` | Roteiro da demonstração ao vivo |
| `vm/LEIA-ME.txt` | Resumo dos comandos, que vai junto para a VM |
| `evidencias/` | As capturas de tela do relatório, em tamanho original |

## Requisitos

- VM com Ubuntu 24.04 LTS (o instalador também aceita Debian), acesso `sudo` e internet para o `apt`.
- Na UFSC: VM criada pelo idUFSC e, fora do campus, VPN da UFSC conectada.

## Instalação

No notebook (PowerShell), copie a pasta `vm` para a VM e entre nela:

```powershell
scp -r .\vm USUARIO@NOME_DA_VM:~/mini-hostinger
ssh USUARIO@NOME_DA_VM
```

Na VM:

```bash
cd ~/mini-hostinger
sudo bash instalar.sh
```

O instalador grava tudo em `/var/log/mini-hostinger-instalacao.log` e termina mostrando os serviços ativos e as portas em escuta. Se o IP que ele mostrar for diferente do IP que o notebook enxerga, rode de novo com `sudo MH_IP=IP_DA_VM bash instalar.sh`.

## Uso

```bash
sudo mh criar padaria padaria.test --wordpress   # cria um cliente completo (9 passos)
sudo mh testar padaria                           # 13 testes automáticos
sudo mh info padaria                             # acessos e senhas do cliente
sudo mh listar                                   # todos os clientes
sudo mh emails padaria                           # caixa de entrada, lida por IMAP
sudo mh status                                   # serviços e portas
sudo mh backup padaria                           # backup em /var/backups/mini-hostinger
sudo mh remover padaria --sim                    # backup e remoção do cliente
sudo mh ajuda                                    # lista de comandos
```

## Ver os sites no navegador do notebook

Os domínios `.test` não existem na internet, então o Windows precisa encontrá-los pelo arquivo `hosts`. Num PowerShell aberto como Administrador:

```powershell
Add-Content -Path "$env:windir\System32\drivers\etc\hosts" -Value "`r`nIP_DA_VM padaria.test www.padaria.test painel.minihost.test"
```

Para o navegador aceitar o HTTPS, baixe `http://IP_DA_VM/mini-hostinger-ca.crt` e importe a CA do laboratório:

```powershell
Import-Certificate -FilePath "$HOME\Downloads\mini-hostinger-ca.crt" -CertStoreLocation Cert:\CurrentUser\Root
```

A CA só consegue assinar nomes `.test` (extensão `nameConstraints`), então não serve para falsificar sites reais. Depois disso, abra `https://padaria.test`, `https://padaria.test/teste.php` e `http://painel.minihost.test`.

## Resultado

Na VM `hostinho.mateus.nunes.vms.ufsc.br` (Ubuntu 24.04.2 LTS), em 7 de dezembro de 2026, os clientes `padaria` e `oficina` passaram nos 13 testes do `mh testar`.

## Uso de IA

O uso de IA foi liberado neste trabalho, e tive bastante apoio do Claude (Anthropic) para planejar a arquitetura, escrever e depurar os scripts, entender a configuração dos serviços e redigir o relatório. A criação da VM, a instalação, os testes e as capturas de tela foram feitos por mim, na VM da UFSC.
