<?php
/**
 * Mini Hostinger — painel do provedor (somente leitura)
 * Mostra o estado dos serviços (testando as portas), recursos da VM e os clientes hospedados.
 * Instalado pelo instalar.sh em /var/www/mini-hostinger/index.php
 */
date_default_timezone_set('America/Sao_Paulo');
$h = fn($s) => htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');

// ---------------------------------------------------------------- clientes (lista pública, sem senhas)
$clientes = [];
$csv = '/var/lib/mini-hostinger/clientes.csv';
if (is_readable($csv)) {
    $linhas = file($csv, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [];
    array_shift($linhas);
    foreach ($linhas as $l) {
        $c = explode(';', $l);
        if (count($c) >= 4) {
            $clientes[] = ['nome' => $c[0], 'dominio' => $c[1], 'wp' => $c[2] === '1', 'criado' => $c[3]];
        }
    }
}

// ---------------------------------------------------------------- serviços: a porta responde?
function porta_aberta(int $porta): bool {
    $s = @fsockopen('127.0.0.1', $porta, $errno, $errstr, 0.4);
    if ($s) { fclose($s); return true; }
    return false;
}
$servicos = [
    ['HTTPS', 443, 'nginx', 'Sites dos clientes com TLS (SNI)'],
    ['HTTP', 80, 'nginx', 'Redireciona os sites para HTTPS'],
    ['DNS', 53, 'BIND9', 'Zonas dos domínios hospedados'],
    ['SMTP', 25, 'Postfix', 'Recebe e entrega e-mails'],
    ['IMAP', 143, 'Dovecot', 'Leitura de e-mails (também 993)'],
    ['POP3', 110, 'Dovecot', 'Leitura de e-mails (também 995)'],
    ['SFTP', 22, 'OpenSSH', 'Envio de arquivos, com chroot'],
    ['MySQL', 3306, 'MariaDB', 'Bancos dos clientes (só localhost)'],
];
$ativos = 0;
foreach ($servicos as $i => $s) {
    $servicos[$i][] = porta_aberta($s[1]);
    if ($servicos[$i][4]) $ativos++;
}

// ---------------------------------------------------------------- recursos da VM
$uptime_s = (int) (float) (explode(' ', (string) @file_get_contents('/proc/uptime'))[0] ?? 0);
$dias = intdiv($uptime_s, 86400);
$horas = intdiv($uptime_s % 86400, 3600);
$minutos = intdiv($uptime_s % 3600, 60);
$uptime = ($dias ? "{$dias}d " : '') . "{$horas}h {$minutos}min";

$mem = [];
foreach ((@file('/proc/meminfo') ?: []) as $l) {
    $partes = explode(':', $l, 2);
    if (count($partes) === 2) $mem[trim($partes[0])] = (int) trim($partes[1]);
}
$mem_total = ($mem['MemTotal'] ?? 0) / 1048576;                       // GiB
$mem_uso = $mem_total - (($mem['MemAvailable'] ?? 0) / 1048576);
$mem_pct = $mem_total > 0 ? round(100 * $mem_uso / $mem_total) : 0;

$disco_total = (@disk_total_space('/') ?: 0) / 1073741824;
$disco_uso = $disco_total - ((@disk_free_space('/') ?: 0) / 1073741824);
$disco_pct = $disco_total > 0 ? round(100 * $disco_uso / $disco_total) : 0;

$host = gethostname() ?: 'servidor';
$ip = $_SERVER['SERVER_ADDR'] ?? '';
?><!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Mini Hostinger — Painel</title>
<style>
  :root {
    --fundo: #f4f6f8; --cartao: #ffffff; --texto: #0f172a; --suave: #5b6779; --linha: #e3e8ee;
    --marca: #0f766e; --marca-2: #115e59; --marca-clara: #ccfbf1; --ok: #15803d; --ruim: #b91c1c;
  }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
         background: var(--fundo); color: var(--texto); }
  header { background: linear-gradient(120deg, var(--marca), var(--marca-2)); color: #fff; padding: 28px 16px 72px; }
  .topo, main { max-width: 1080px; margin: 0 auto; }
  .topo { display: flex; flex-wrap: wrap; gap: 16px; align-items: center; justify-content: space-between; }
  .logo { display: flex; gap: 14px; align-items: center; }
  .logo .selo { width: 48px; height: 48px; border-radius: 14px; background: #fff; color: var(--marca);
                display: grid; place-items: center; font-weight: 800; font-size: 20px; letter-spacing: -1px; }
  .logo h1 { margin: 0; font-size: 24px; }
  .logo p { margin: 2px 0 0; opacity: .85; font-size: 14px; }
  .maquina { text-align: right; font-size: 14px; opacity: .9; }
  .maquina code { background: rgba(255,255,255,.15); padding: 2px 8px; border-radius: 6px; }
  main { padding: 0 16px 48px; margin-top: -48px; }
  .grade { display: grid; gap: 16px; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); }
  .cartao { background: var(--cartao); border-radius: 14px; padding: 18px 20px;
            box-shadow: 0 1px 3px rgba(15,23,42,.08), 0 8px 24px rgba(15,23,42,.06); }
  .kpi .rotulo { color: var(--suave); font-size: 13px; }
  .kpi .valor { font-size: 28px; font-weight: 700; margin-top: 4px; font-variant-numeric: tabular-nums; }
  .kpi .sub { color: var(--suave); font-size: 13px; margin-top: 2px; }
  .barra { height: 6px; background: var(--linha); border-radius: 99px; margin-top: 10px; overflow: hidden; }
  .barra span { display: block; height: 100%; background: var(--marca); }
  h2 { font-size: 18px; margin: 32px 0 12px; }
  .servico { display: flex; gap: 12px; align-items: flex-start; }
  .ponto { width: 10px; height: 10px; border-radius: 50%; margin-top: 6px; flex: none; }
  .ponto.ok { background: var(--ok); box-shadow: 0 0 0 4px #dcfce7; }
  .ponto.ruim { background: var(--ruim); box-shadow: 0 0 0 4px #fee2e2; }
  .servico strong { display: block; }
  .servico small { color: var(--suave); }
  .tabela { overflow-x: auto; padding: 0; }
  table { width: 100%; border-collapse: collapse; min-width: 560px; }
  th, td { text-align: left; padding: 12px 20px; border-bottom: 1px solid var(--linha); }
  th { font-size: 12px; text-transform: uppercase; letter-spacing: .04em; color: var(--suave); }
  tr:last-child td { border-bottom: 0; }
  .tag { display: inline-block; padding: 2px 10px; border-radius: 99px; font-size: 12px; font-weight: 600;
         background: var(--marca-clara); color: var(--marca-2); }
  .tag.cinza { background: #eef2f6; color: #334155; }
  a { color: var(--marca); }
  .vazio { padding: 28px 20px; color: var(--suave); }
  pre { background: #0f172a; color: #e2e8f0; padding: 16px 18px; border-radius: 12px; overflow-x: auto;
        font-size: 13.5px; line-height: 1.6; margin: 0; }
  pre b { color: #5eead4; font-weight: 600; }
  footer { color: var(--suave); font-size: 13px; text-align: center; margin-top: 36px; }
</style>
</head>
<body>
<header>
  <div class="topo">
    <div class="logo">
      <div class="selo">MH</div>
      <div>
        <h1>Mini Hostinger</h1>
        <p>Painel do provedor · hospedagem compartilhada em Linux</p>
      </div>
    </div>
    <div class="maquina">
      Servidor <code><?= $h($host) ?></code><?= $ip ? ' · IP <code>' . $h($ip) . '</code>' : '' ?><br>
      Atualizado em <?= date('d/m/Y H:i:s') ?>
    </div>
  </div>
</header>

<main>
  <section class="grade">
    <div class="cartao kpi">
      <div class="rotulo">Clientes hospedados</div>
      <div class="valor"><?= count($clientes) ?></div>
      <div class="sub"><?= count(array_filter($clientes, fn($c) => $c['wp'])) ?> com WordPress</div>
    </div>
    <div class="cartao kpi">
      <div class="rotulo">Serviços respondendo</div>
      <div class="valor"><?= $ativos ?>/<?= count($servicos) ?></div>
      <div class="sub">teste de porta TCP em 127.0.0.1</div>
    </div>
    <div class="cartao kpi">
      <div class="rotulo">Memória em uso</div>
      <div class="valor"><?= $mem_pct ?>%</div>
      <div class="sub"><?= number_format($mem_uso, 1, ',', '.') ?> de <?= number_format($mem_total, 1, ',', '.') ?> GiB</div>
      <div class="barra"><span style="width: <?= (int) $mem_pct ?>%"></span></div>
    </div>
    <div class="cartao kpi">
      <div class="rotulo">Disco em uso (/)</div>
      <div class="valor"><?= $disco_pct ?>%</div>
      <div class="sub"><?= number_format($disco_uso, 1, ',', '.') ?> de <?= number_format($disco_total, 1, ',', '.') ?> GiB · no ar há <?= $h($uptime) ?></div>
      <div class="barra"><span style="width: <?= (int) $disco_pct ?>%"></span></div>
    </div>
  </section>

  <h2>Serviços</h2>
  <section class="grade">
    <?php foreach ($servicos as [$proto, $porta, $soft, $desc, $ok]): ?>
      <div class="cartao servico">
        <span class="ponto <?= $ok ? 'ok' : 'ruim' ?>" title="<?= $ok ? 'respondendo' : 'sem resposta' ?>"></span>
        <div>
          <strong><?= $h($proto) ?> · porta <?= (int) $porta ?></strong>
          <small><?= $h($soft) ?> — <?= $h($desc) ?></small>
        </div>
      </div>
    <?php endforeach; ?>
  </section>

  <h2>Clientes</h2>
  <section class="cartao tabela">
    <?php if (!$clientes): ?>
      <div class="vazio">Nenhum cliente ainda. No servidor, rode: <code>sudo mh criar padaria padaria.test --wordpress</code></div>
    <?php else: ?>
      <table>
        <thead><tr><th>Cliente</th><th>Domínio</th><th>Tipo</th><th>Criado em</th><th>Diagnóstico</th></tr></thead>
        <tbody>
        <?php foreach ($clientes as $c): ?>
          <tr>
            <td><strong><?= $h($c['nome']) ?></strong></td>
            <td><a href="https://<?= $h($c['dominio']) ?>/" target="_blank" rel="noopener">https://<?= $h($c['dominio']) ?></a></td>
            <td><span class="tag <?= $c['wp'] ? '' : 'cinza' ?>"><?= $c['wp'] ? 'WordPress' : 'HTML/PHP' ?></span></td>
            <td><?= $h($c['criado']) ?></td>
            <td><a href="https://<?= $h($c['dominio']) ?>/teste.php" target="_blank" rel="noopener">teste.php</a></td>
          </tr>
        <?php endforeach; ?>
        </tbody>
      </table>
    <?php endif; ?>
  </section>

  <h2>Como o provedor é operado</h2>
  <pre><b>sudo mh criar</b> padaria padaria.test --wordpress   # usuário, site, PHP, banco, HTTPS, DNS e e-mail
<b>sudo mh testar</b> padaria                            # verifica cada serviço do cliente
<b>sudo mh listar</b>                                    # clientes, disco, banco e e-mails
<b>sudo mh status</b>                                    # serviços e portas do servidor
<b>sudo mh remover</b> padaria                           # backup + remoção completa</pre>

  <footer>
    Mini Hostinger · trabalho final de CIN8024 — UFSC · 2026.2 ·
    <a href="/mini-hostinger-ca.crt">baixar o certificado da CA do laboratório</a>
  </footer>
</main>
</body>
</html>
