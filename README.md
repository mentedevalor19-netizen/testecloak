# YellowTDS no Coolify

Esses arquivos (`Dockerfile`, `nginx-site.conf`, `supervisord.conf`, `entrypoint.sh` e a pasta
`YellowTDS-multipleconfigs/code/` vendorizada) buildam o YellowTDS (branch `multipleconfigs`) como um
único container nginx + php8.4-fpm, com config gerada a partir de variáveis de ambiente do Coolify em
vez de editar arquivo dentro do container. O `install.sh` oficial assume Debian/Ubuntu com
`systemd`/`sudo` e certbot próprio — não roda dentro de um container, por isso este Dockerfile
reimplementa os mesmos pacotes/extensões/permissões dele, mas sem certbot (o Coolify já cuida de TLS
via Traefik).

O código do YellowTDS em si (pasta `YellowTDS-multipleconfigs/code/`) é copiado do build context, não
baixado da internet durante o build — evita depender do GitHub estar acessível no momento do build e
deixa o código auditável/editável direto no repo antes do deploy.

## Materiais

- Instância Coolify já com um servidor conectado.
- Conta num host de git (GitHub, GitLab ou Gitea) para hospedar este diretório inteiro — o Coolify
  builda a partir de um repositório, não de um Dockerfile colado solto (colar só o Dockerfile não traz
  os outros arquivos nem o código pro build context).
- Um domínio (ou subdomínio) com DNS A/AAAA apontando pro Coolify, para o Traefik emitir certificado.

## Passo 1 — subir o repositório de build

1. Crie um repositório git novo (pode ser privado) e suba este diretório inteiro na raiz dele —
   `Dockerfile`, `nginx-site.conf`, `supervisord.conf`, `entrypoint.sh`, `README.md` e
   `YellowTDS-multipleconfigs/code/` com todo o código. Nenhum segredo vai nesse repositório — a senha
   de admin entra depois como variável de ambiente no Coolify, e `code/db/*.db`, `code/bases/*.mmdb` e
   `code/settings.local.php` (dados/segredos de runtime) não devem ser versionados — confira que não
   foram copiados junto antes de commitar.
2. Confirme que `Dockerfile`, `nginx-site.conf`, `supervisord.conf` e `entrypoint.sh` estão na raiz do
   repo (não dentro de uma subpasta), porque o Dockerfile usa `COPY nginx-site.conf ...` sem caminho; e
   que `YellowTDS-multipleconfigs/code/` mantém exatamente esse caminho relativo, porque é o que o
   `COPY YellowTDS-multipleconfigs/code/ /var/www/html/` do Dockerfile espera.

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

Esse único ponto de montagem cobre dois tipos de persistência diferentes, porque `db/` e `bases/`
carregam código/dados estáticos do projeto (`db.php`, `db.sql`, `default.json`, `common.json`,
`bots.txt`, `geoip2.phar`, a árvore de regex do DeviceDetector) e não podem ser substituídos por um
symlink pra pasta vazia sem perder esses arquivos:

- `logs/`, `ycclogs/`, `tmp/`, `backups/` e `caching/` — só têm `.gitkeep` no projeto real, então o
  `entrypoint.sh` troca a pasta inteira por um symlink pra `/data/<pasta>` no primeiro boot.
- `db/` — fica como veio na imagem; só o arquivo SQLite (`clicks.db` por padrão, + `-wal`/`-shm`) vira
  symlink pra `/data/db/`. `db.php`/`db.sql`/`default.json`/`common.json` continuam no container.
- `bases/` — fica como veio na imagem, sem volume. Só `country.mmdb` e `asn.mmdb` são regravados ali
  a cada boot (poucos segundos de download, mesma fonte do instalador oficial), sem apagar o resto.

Sem o volume em `/data`, cada redeploy apaga o banco SQLite de cliques e as estatísticas.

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

1. Clique **Deploy**. O build parte do `php:8.4-fpm-bookworm`, instala nginx/supervisor e as extensões
   (`sqlite3`, `pdo_sqlite`, `mbstring`, `zip`, `curl`, `apcu`, `maxminddb`), e copia
   `YellowTDS-multipleconfigs/code/` do próprio repositório pro document root.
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
