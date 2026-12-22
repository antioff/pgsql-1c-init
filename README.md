# pgsql-1c-init: настройка PostgreSQL под 1С (ALT Linux p11, AltLinux)

Скрипт `/usr/sbin/pgsql-1c-init` для сервера PostgreSQL из сборки 1С
(`postgresql17-1C-server` или `postgresql18-1C-server` из p11):

1. если кластера нет (`/var/lib/pgsql/data` пуст), создаёт его с локалью
   `ru_RU.UTF-8`, паролем `postgres`, входом по сокету `peer` и по сети
   `scram-sha-256`, включает и запускает службу `postgresql`;
2. спрашивает память и ядра для PostgreSQL и тип дисков (по умолчанию вся
   память, все ядра, SSD) и считает рекомендации;
3. по каждому параметру показывает текущее значение, пояснение и
   рекомендацию, ставит через `ALTER SYSTEM` (`postgresql.auto.conf`);
4. ставит `vm.swappiness` (`/etc/sysctl.d/90-pgsql-1c.conf`);
5. перезапускает PostgreSQL и показывает итог.

Повторный запуск безопасен: кластер не пересоздаётся.

## Описание программы

### Что это и для чего

PostgreSQL сразу после установки настроен под очень слабую машину, и 1С на нём
работает медленно. `pgsql-1c-init` делает первую настройку за один запуск: создаёт
кластер с русской локалью, задаёт пароль, подбирает параметры под память, ядра и
диски сервера и под рекомендации 1С.

### Установка

От root:

```bash
apt-get update && apt-get install postgresql18-1C-server postgresql18-1C-contrib pgsql-1c-init
```

### Настройка

Файла настроек у скрипта нет, есть ключи (таблица в разделе
[Использование](#использование-от-root)). Что он меняет в системе:

| Файл | Что в нём |
|---|---|
| `/var/lib/pgsql/data` | сам кластер |
| `postgresql.auto.conf` в нём | параметры, заданные скриптом |
| `pg_hba.conf` в нём | кто и откуда может подключаться |
| `/etc/sysctl.d/90-pgsql-1c.conf` | `vm.swappiness` |

Если на том же сервере работает сервер 1С, отдайте PostgreSQL не всю память, а
примерно половину: ключ `-m`.

### Как пользоваться

1. Запустить `pgsql-1c-init`, ответить на вопросы. Ввод без ответа принимает
   рекомендацию.
2. Записать пароль `postgres`.
3. Если сервер 1С на другой машине, разрешить ему вход (пример ниже).
4. Создать базу из 1С.

Изменились память или диски: запустить скрипт ещё раз, данные он не трогает.

### Примеры

Сервер 32 ГБ, рядом работает сервер 1С, диски SSD:

```bash
pgsql-1c-init -m 16384 -c 8 -d ssd
```

Без вопросов, пароль из файла:

```bash
install -m0600 /dev/null /root/pgpass
nano /root/pgpass
pgsql-1c-init -y -p /root/pgpass
rm /root/pgpass
```

Пустить сервер 1С с другой машины (от root): в `/var/lib/pgsql/data/pg_hba.conf`
добавить строку

```
host  all  all  АДРЕС_СЕРВЕРА_1С/32  scram-sha-256
```

и перечитать настройки: `systemctl reload postgresql`. Адрес, на котором слушает
PostgreSQL, задаёт `listen_addresses`.

Вернуть один параметр к значению по умолчанию:

```bash
runuser -u postgres -- psql -c 'ALTER SYSTEM RESET work_mem'
systemctl reload postgresql
```

### Быстрые команды

| Задача | Команда (от root) |
|---|---|
| состояние | `systemctl status postgresql` |
| войти в psql | `runuser -u postgres -- psql` |
| список баз с размером | `runuser -u postgres -- psql -c '\l+'` |
| значение параметра | `runuser -u postgres -- psql -c 'SHOW shared_buffers'` |
| что задано скриптом | `cat /var/lib/pgsql/data/postgresql.auto.conf` |
| кто подключён | `runuser -u postgres -- psql -c 'SELECT datname,usename,state FROM pg_stat_activity'` |
| копия базы | `runuser -u postgres -- pg_dump -Fc buh > buh.dump` |
| сменить пароль | `runuser -u postgres -- psql -c '\password postgres'` |

### Что проверено

Ключи, пути и формулы взяты из скрипта. Скрипт проверяется в чистой сборочной
среде, способ описан ниже.

## Использование (от root)

```bash
apt-get update && apt-get install postgresql18-1C-server postgresql18-1C-contrib pgsql-1c-init
pgsql-1c-init                          # по вопросам
pgsql-1c-init -y -p /root/pgpass       # без вопросов, пароль postgres из файла
pgsql-1c-init -y -m 16384 -c 8 -d raid # 16 ГБ, 8 ядер, RAID
```

Ключи: `-y` без вопросов; `-m` память в МБ; `-c` ядра; `-d ssd|raid|hdd`;
`-p` файл с паролем `postgres` (для нового кластера с `-y` обязателен).

Как считаются значения:

| Параметр | Значение |
|---|---|
| shared_buffers | память/4 |
| effective_cache_size | память − shared_buffers |
| work_mem | память/32, от 32 до 512 МБ |
| maintenance_work_mem | work_mem×4, от 256 МБ до 4 ГБ |
| autovacuum_max_workers | ядра/4, от 4 до 16 |
| random_page_cost | SSD 1.1, RAID 1.5, HDD 4 |
| effective_io_concurrency | SSD 200, RAID 4, HDD 2 |

Остальное (synchronous_commit off, max_locks_per_transaction 256,
standard_conforming_strings off, plantuner и online_analyze для
временных таблиц и т.д.) по рекомендациям 1С
(https://its.1c.ru/db/metod8dev/content/5866/hdoc), список с пояснениями
в самом скрипте.

## Что внутри

| Путь | Что это |
|---|---|
| `pgsql-1c-init.sh` | скрипт (ставится как `/usr/sbin/pgsql-1c-init`) |
| `pgsql-1c-init.spec` | spec пакета; `tested_pg`: версии PostgreSQL-1C, на которых проверен скрипт |
| `.gear/rules` | gear копирует скрипт в src.rpm |
| `update-sources.sh` | проверка новых версий PostgreSQL-1C в p11 (`-a`: отметить проверенной, `-c`: и собрать) |

## Сборка и выкладка

```bash
~/aflinux/git/RPM/build-gear.sh pgsql-1c-init
```

Собирает закоммиченное состояние в hasher `~/hasher_p11`, кладёт rpm в
`~/aflinux/repo/x86_64/RPMS.aflinux`, src.rpm в
`~/aflinux/repo/srpm`, пересобирает индексы, пушит на GitHub.
Вручную:

```bash
cd ~/aflinux/git/RPM/pgsql-1c-init
gear --hasher -- hsh --apt-config=$HOME/apt/apt.conf.p11.x86_64 --no-sisyphus-check ~/hasher_p11
cp ~/hasher_p11/repo/noarch/RPMS.hasher/pgsql-1c-init-*.rpm ~/aflinux/repo/x86_64/RPMS.aflinux/ 2>/dev/null ||
	cp ~/hasher_p11/repo/x86_64/RPMS.hasher/pgsql-1c-init-*.rpm ~/aflinux/repo/x86_64/RPMS.aflinux/
cp ~/hasher_p11/repo/SRPMS.hasher/pgsql-1c-init-*.src.rpm ~/aflinux/repo/srpm/
genbasedir --bloat --topdir=$HOME/aflinux/repo x86_64 aflinux
```

## Обновление пакета

Исходник свой, скачивать нечего. Меняется окружение: новые версии
PostgreSQL-1C в p11.

### A. Проверка новых версий PostgreSQL-1C (скриптом)

```bash
cd ~/aflinux/git/RPM/pgsql-1c-init
./update-sources.sh        # есть ли в p11 postgresqlNN-1C-server новее проверенных
./update-sources.sh -a     # после проверки: дописать версию в tested_pg, Release+1, changelog
./update-sources.sh -a -c  # то же + коммит, тег, сборка и выкладка
```

### B. Новая версия PostgreSQL (что проверить руками)

1. Release notes новой версии: удалённые и переименованные параметры
   (так в 15 исчез `stats_temp_directory`). Убрать или переименовать их в
   `set_param` в скрипте.
2. Есть ли `plantuner.so` и `online_analyze.so` в новом
   `postgresqlNN-1C-server` (`rpm -qlp ... | grep plantuner`).
3. Прогон в hasher (см. «Проверка» ниже) на новой версии.
4. `./update-sources.sh -a -c`.

### C. Правка скрипта

1. Поправить `pgsql-1c-init.sh`, `Release` +1,
   `add_changelog -e "- что сделано" pgsql-1c-init.spec`.
2. `git add -A && gear-commit && gear-create-tag`
3. `~/aflinux/git/RPM/build-gear.sh pgsql-1c-init`

Ошибочный тег: `git tag -d <тег>`, поправить, `gear-create-tag -f`.

## Проверка в hasher (без своей машины с PostgreSQL)

systemd в hasher нет, поэтому `systemctl` подменяется на `pg_ctl`. Вход
peer в hasher не работает (пользователи подменены), поэтому подменённый
`systemctl` перед запуском ставит в `pg_hba.conf` trust. Ошибка `sysctl` про
`vm.swappiness` в hasher ожидаема. Проверено на 0.2-alt3 с
postgresql18-1C-server 18.7:

```bash
hsh --initroot-only --apt-config=$HOME/apt/apt.conf.p11.x86_64 --no-sisyphus-check ~/hasher_p11
hsh-install ~/hasher_p11 postgresql18-1C-server glibc-locales util-linux procps \
	~/aflinux/repo/x86_64/RPMS.aflinux/pgsql-1c-init-*.rpm
cat > ~/hasher_p11/chroot/.in/t.sh <<'T'
printf '#!/bin/sh\ncase "$1" in enable) shift ;; esac\ncase "$1" in --now) shift ;; esac\nsed -i "s/ peer$/ trust/" /var/lib/pgsql/data/pg_hba.conf\nrunuser -u postgres -- pg_ctl -D /var/lib/pgsql/data -w -l /tmp/pg.log ${1%%%%.*} >/dev/null 2>&1 || runuser -u postgres -- pg_ctl -D /var/lib/pgsql/data -w -l /tmp/pg.log start\n' > /usr/local/bin/systemctl
chmod +x /usr/local/bin/systemctl; export PATH=/usr/local/bin:$PATH
echo secret > /tmp/pw; pgsql-1c-init -y -p /tmp/pw -m 8192 -c 4
runuser -u postgres -- psql -Atc 'show shared_preload_libraries' -c 'show shared_buffers'
T
hsh-run --rooter --mountpoints=/proc ~/hasher_p11 -- sh /.in/t.sh
```

## Что встроено и почему

Ничего: только скрипт, всё остальное системное (PostgreSQL-1C,
util-linux, procps).

## Зеркало на GitHub

Репозиторий https://github.com/antioff/pgsql-1c-init (публичный: свой скрипт
под GPL), remote `github`. Пуш идёт сам в конце каждой
`build-gear.sh pgsql-1c-init`; после коммита без сборки:
`~/aflinux/git/RPM/push-github.sh pgsql-1c-init`.
