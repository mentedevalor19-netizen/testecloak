# YellowTDS no Coolify

Esses 4 arquivos (`Dockerfile`, `nginx-site.conf`, `supervisord.conf`, `entrypoint.sh`) buildam o YellowTDS
(branch `multipleconfigs`) como um único container nginx + php8.4-fpm, com config gerada a partir de
variáveis de ambiente do Coolify em vez de editar arquivo dentro do container. O `install.sh` oficial
assume Debian/Ubuntu com `systemd`/`sudo` e certbot próprio — não roda dentro de um container, por isso
este Dockerfile reimplementa os mesmos pacotes/extensões/permissões dele, mas sem certbot (o Coolify já
cuida de TLS via Traefik).

## Materiais

- Instância Coolify já com um servidor conectado.
- Conta num host de git (GitHub, GitLab ou Gitea) para hospedar esses 4 arquivos — o Coolify builda a
  partir de um repositório, não de um Dockerfile colado solto (colar só o Dockerfile não traz os outros
  3 arquivos pro build context).
- Um domínio (ou subdomínio) com DNS A/AAAA apontando pro Coolify, para o Traefik emitir certificado.

## Passo 1 — subir o repositório de build

1. Crie um repositório git novo (pode ser privado) e suba só estes 4 arquivos na raiz dele. Nenhum
   segredo vai nesse repositório — a senha de admin entra depois como variável de ambiente no Coolify.
2. Confirme que os 4 arquivos estão na raiz do repo (não dentro de uma subpasta), porque o Dockerfile
   usa `COPY nginx-site.conf ...` sem caminho.

## Passo 2 — criar a aplicação no Coolify

1. Em **Projects → New Resource → Application**, escolha o repositório do passo 1.
2. Em **Build Pack**, selecione **Dockerfile**. O Coolify detecta o `Dockerfile` na raiz automaticamente.
3. Em **Ports Exposes**, deixe `80`.
4. Em **Domains**, defina o domínio/subdomínio (ex. `tds.seudominio.com`). O Coolify gera o certificado
   Let's Encrypt sozinho na primeira vez que a aplicação ficar acessível nesse domínio.

## Passo 3 — storage persistente

Na aba **Storages** da aplicação, adicione um volume:

- **Source path**: um nome qualquer, ex. `yellowtds-data`.
- **Destination path**: `/data`.

Esse único ponto de montagem cobre `db/`, `logs/`, `ycclogs/`, `tmp/`, `backups/`, `bases/` e `caching/`
— o `entrypoint.sh` symlinka cada uma dessas pastas de dentro do container pra dentro de `/data` no
primeiro boot. Sem esse volume, cada redeploy apaga o banco SQLite de cliques e as estatísticas.

## Passo 4 — variáveis de ambiente

Na aba **Environment Variables**, adicione:

| Variável | Obrigatória | Efeito |
|---|---|---|
| `ADMIN_PASSWORD` | sim | Senha do painel `/admin/`. O container recusa subir sem ela (ver `entrypoint.sh`), pra não herdar a senha padrão `12345qweasd` do projeto. |
| `ADMIN_PATH` | não (default `admin`) | Caminho do painel. Trocar de `admin` pra algo aleatório reduz scan automatizado. |
| `ADMIN_IP` | não | IP(s) liberados pro painel, separados por vírgula. Deixe vazio só em teste. |
| `ADMIN_DOMAIN` | não | Domínio exclusivo do painel admin, se você quiser separar do domínio de tráfego. |
| `DB_CONNECTION` | não (default `clicks.db`) | Nome do arquivo SQLite dentro de `db/`. |
| `DEBUG` | não (default `false`) | `true` só em diagnóstico — nunca em produção. |
| `TIMEZONE` | não (default `UTC`) | Timezone PHP, ex. `America/Sao_Paulo`. |
| `API_KEY` | não | Chave de API do YellowTDS, 16–128 caracteres, se for usar `code/api/phpconnect.php`. |

Marque `ADMIN_PASSWORD`, `ADMIN_IP` e `API_KEY` como **secret/sensitive** no Coolify (campo de olho
fechado) — eles acabam em `settings.local.php`, que o nginx já bloqueia de acesso externo, mas não
precisam aparecer em claro na UI do Coolify.

## Passo 5 — deploy

1. Clique **Deploy**. O build baixa o PHP 8.4, as extensões (`sqlite3`, `pdo_sqlite`, `mbstring`, `zip`,
   `curl`, `apcu`, `maxminddb`), e o zip da branch `multipleconfigs` do YellowTDS.
2. No primeiro start, o `entrypoint.sh` cria as pastas em `/data`, baixa `country.mmdb` e `asn.mmdb`
   (GeoLite2, mesma fonte do instalador oficial: `sapics/ip-location-db`), e escreve
   `settings.local.php` com os valores das variáveis de ambiente.
3. Acesse `https://seudominio/<ADMIN_PATH>/` e entre com `ADMIN_PASSWORD`. A partir daí, qualquer
   mudança de configuração (inclusive trocar a senha) é feita pelo próprio botão **Settings** do painel,
   não mais pelas variáveis de ambiente — o `entrypoint.sh` só escreve `settings.local.php` se ele ainda
   não existir, pra não sobrescrever o que você mudar na UI em cada redeploy.

## Passo 6 — cron de cotação de moeda

O YellowTDS espera rodar `cron/refresh_currency_rates.php` de hora em hora (é o que o `install.sh`
registra via `/etc/cron.d`). Dentro de um container isso não roda sozinho. Na aba **Scheduled Tasks**
da aplicação no Coolify, adicione:

- **Command**: `php /var/www/html/cron/refresh_currency_rates.php`
- **Frequency**: `0 * * * *`

## Nota operacional — health check

Se você ligar o health check HTTP do Coolify apontando pra `/`, cada ping vira uma requisição real que
passa pelo `tds.php` e é logada como clique da campanha Traffic Back — isso polui as estatísticas com
um "clique" por verificação. Ou desligue o health check HTTP e deixe só o TCP check na porta 80, ou
aponte-o pra um path que o nginx responda direto sem cair no `index.php` (ex. crie
`code/healthz.html` com um texto qualquer e aponte o health check pra `/healthz.html`).

## O que este setup não cobre

- Renomear `adminPath`, `dbConnection` ou `cachingDir` pelo painel admin depois do deploy renomeia
  diretórios/arquivos reais — confirme que o volume em `/data` tem espaço e que você não está nesse
  meio-tempo rodando duas réplicas do mesmo container (o SQLite não tolera dois processos escrevendo
  concorrentemente).
- Múltiplas réplicas/escala horizontal: o YellowTDS usa SQLite como storage, que não é seguro para
  mais de um processo escritor simultâneo. Rode uma única instância.
