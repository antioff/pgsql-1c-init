#!/bin/bash
# pgsql-1c-init: первичная настройка PostgreSQL для 1С (пакеты ALT
# postgresql17-1C-server или postgresql18-1C-server).
#
# Что делает:
#  1) если кластера ещё нет (/var/lib/pgsql/data пуст): создаёт его с
#     локалью ru_RU.UTF-8 (нужна 1С), паролем пользователя postgres,
#     входом по сокету peer и по сети scram-sha-256, включает и запускает
#     службу postgresql;
#  2) спрашивает (или берёт из ключей) память и число ядер для PostgreSQL и
#     тип дисков, считает по ним рекомендуемые значения;
#  3) по каждому параметру показывает текущее значение, пояснение и
#     рекомендацию, применяет через ALTER SYSTEM (файл postgresql.auto.conf);
#  4) ставит vm.swappiness (файл /etc/sysctl.d/90-pgsql-1c.conf);
#  5) перезапускает службу и показывает postgresql.auto.conf.
# Запускать от root. Повторный запуск безопасен: кластер не пересоздаётся,
# параметры просто переустанавливаются.
#
# Запуск: pgsql-1c-init [-y] [-m ОЗУ_МБ] [-c ЯДРА] [-d ssd|raid|hdd] [-p ПАРОЛЬ_ФАЙЛ]
#   -y   не задавать вопросов, взять рекомендуемые значения
#   -m   память для PostgreSQL, МБ (по умолчанию вся память машины)
#   -c   ядер для PostgreSQL (по умолчанию все)
#   -d   тип дисков (по умолчанию ssd): влияет на random_page_cost и
#        effective_io_concurrency
#   -p   файл с паролем postgres для нового кластера (иначе спросит)
set -eu

PGDATA="${PGDATA:-/var/lib/pgsql/data}"
YES=0; RAM=""; CPU=""; DISK=ssd; PWFILE=""
while getopts ym:c:d:p:h o; do
	case "$o" in
		y) YES=1 ;;
		m) RAM="$OPTARG" ;;
		c) CPU="$OPTARG" ;;
		d) DISK="$OPTARG" ;;
		p) PWFILE="$OPTARG" ;;
		*) sed -n '2,/^set -eu/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2 ;;
	esac
done
case "$DISK" in ssd|raid|hdd) ;; *) echo "-d: ssd, raid or hdd" >&2; exit 2 ;; esac
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
command -v initdb >/dev/null || { echo "no PostgreSQL server: apt-get install postgresql17-1C-server (or postgresql18-1C-server)" >&2; exit 1; }

# psql от имени postgres по сокету (peer), без пароля
psql_q() { runuser -u postgres -- psql -X -q -t -A -d postgres "$@"; }

# вопрос с ответом по умолчанию; при -y сразу ответ по умолчанию
ask() # $1 вопрос, $2 по умолчанию -> REPLY
{
	if [ "$YES" = 1 ]; then REPLY="$2"; return; fi
	read -r -p "$1 [$2]: " REPLY || true
	[ -n "$REPLY" ] || REPLY="$2"
}

# 1) кластер
if [ -z "$(ls -A "$PGDATA" 2>/dev/null)" ]; then
	echo "== создаю кластер в $PGDATA (локаль ru_RU.UTF-8)"
	T="$(mktemp)"; trap 'rm -f "$T"' EXIT
	if [ -n "$PWFILE" ]; then
		cat "$PWFILE" > "$T"
	elif [ "$YES" = 1 ]; then
		echo "-y without -p: password file for postgres is required" >&2; exit 1
	else
		read -r -s -p "Пароль пользователя postgres: " P; echo
		read -r -s -p "Ещё раз: " P2; echo
		[ "$P" = "$P2" ] || { echo "пароли не совпали" >&2; exit 1; }
		printf '%s\n' "$P" > "$T"
	fi
	chown postgres "$T"; chmod 600 "$T"
	mkdir -p "$PGDATA"; chown postgres:postgres "$PGDATA"; chmod 700 "$PGDATA"
	runuser -u postgres -- initdb --pgdata="$PGDATA" --locale=ru_RU.UTF-8 \
		--auth-local=peer --auth-host=scram-sha-256 --pwfile="$T"
	rm -f "$T"
fi
systemctl enable --now postgresql.service
echo "== PostgreSQL $(psql_q -c 'SHOW server_version')"

# 2) ресурсы
[ -n "$RAM" ] || RAM=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 ))
[ -n "$CPU" ] || CPU="$(nproc)"
ask "Память для PostgreSQL, МБ" "$RAM"; RAM="$REPLY"
ask "Ядер для PostgreSQL" "$CPU"; CPU="$REPLY"
ask "Диски (ssd/raid/hdd)" "$DISK"; DISK="$REPLY"

clamp() { local v=$1; [ "$v" -lt "$2" ] && v=$2; [ "$v" -gt "$3" ] && v=$3; echo "$v"; }
shared_buffers=$(( RAM / 4 ))
work_mem=$(clamp $(( RAM / 32 )) 32 512)
maintenance_work_mem=$(clamp $(( work_mem * 4 )) 256 4096)
autovacuum_max_workers=$(clamp $(( CPU / 4 )) 4 16)
effective_cache_size=$(( RAM - shared_buffers ))
case "$DISK" in
	ssd)  random_page_cost=1.1; effective_io_concurrency=200 ;;
	raid) random_page_cost=1.5; effective_io_concurrency=4 ;;
	hdd)  random_page_cost=4;   effective_io_concurrency=2 ;;
esac

# 3) параметры: имя, значение по умолчанию, пояснение
set_param() # $1 имя, $2 рекомендуемое значение (с единицей), $3 пояснение
{
	local cur
	cur="$(psql_q -c "SELECT current_setting('$1', true)")"
	if [ "$YES" = 0 ]; then
		echo
		echo "-- $1 = $cur"
		echo "   $3"
	fi
	ask "   $1" "$2"
	[ "$REPLY" = "$cur" ] && return 0
	# списочные параметры: каждый элемент отдельной строкой ('a', 'b'),
	# иначе ALTER SYSTEM запишет одно имя "a,b" и сервер не запустится
	local val="'$REPLY'"
	case "$1" in
		*_libraries|search_path) val="'$(echo "$REPLY" | sed "s/ *, */', '/g")'" ;;
	esac
	psql_q -c "ALTER SYSTEM SET $1 TO $val" ||
		echo "   ! $1: значение '$REPLY' не принято" >&2
}

set_param row_security off "Контроль доступа на уровне строк 1С не использует."
set_param ssl off "Шифрование соединений; без него меньше нагрузка на процессор (сервер 1С обычно в той же сети)."
set_param fsync on "Не выключать: без fsync при внезапном выключении можно потерять всю базу."
set_param synchronous_commit off "Не ждать записи WAL при каждом коммите: можно потерять последние доли секунды транзакций, целостность базы сохраняется. Сильно ускоряет 1С."
set_param shared_buffers "${shared_buffers}MB" "Общий кеш страниц: четверть памяти."
set_param temp_buffers 256MB "Память под временные таблицы каждого сеанса (1С их активно использует)."
set_param work_mem "${work_mem}MB" "Память на одну операцию запроса (сортировка, хеш): память/32, от 32 до 512 МБ."
set_param maintenance_work_mem "${maintenance_work_mem}MB" "Память для VACUUM и создания индексов: work_mem*4, от 256 МБ до 4 ГБ."
set_param effective_cache_size "${effective_cache_size}MB" "Оценка дискового кеша для планировщика: память минус shared_buffers."
set_param min_wal_size 1GB "Нижняя граница размера WAL (запас на всплески записи)."
set_param max_wal_size 4GB "Верхняя граница WAL: больше значение, реже контрольные точки, но дольше восстановление после сбоя."
set_param checkpoint_timeout 15min "Интервал контрольных точек."
set_param bgwriter_delay 20ms "Пауза фоновой записи: меньше значение, ровнее запись грязных страниц."
set_param bgwriter_lru_multiplier 4.0 "Во сколько раз фоновая запись опережает недавнюю потребность в буферах."
set_param bgwriter_lru_maxpages 400 "Сколько буферов фоновая запись пишет за раунд."
set_param autovacuum on "Не выключать: без автовакуума база растёт и тормозит."
set_param autovacuum_max_workers "$autovacuum_max_workers" "Процессы автовакуума: ядра/4, не меньше 4."
set_param autovacuum_naptime 20s "Пауза автовакуума между проходами."
set_param max_files_per_process 8000 "Открытых файлов на процесс (у 1С тысячи таблиц и индексов)."
set_param random_page_cost "$random_page_cost" "Цена случайного чтения: 1.1 SSD, 1.5 RAID, 4 HDD."
set_param effective_io_concurrency "$effective_io_concurrency" "Одновременных запросов к дискам: 200 SSD, 4 RAID, 2 HDD."
set_param from_collapse_limit 20 "До скольких элементов FROM планировщик разворачивает подзапросы."
set_param join_collapse_limit 20 "То же для JOIN."
set_param geqo on "Генетический оптимизатор для запросов со многими таблицами."
set_param geqo_threshold 12 "С какого числа таблиц включается генетический оптимизатор."
set_param standard_conforming_strings off "1С экранирует строки обратной косой чертой."
set_param escape_string_warning off "Не предупреждать об экранировании обратной косой чертой."
set_param max_locks_per_transaction 256 "Блокировок на транзакцию: 1С трогает много таблиц сразу, нужно не меньше 256."
set_param max_connections 100 "Одновременных подключений (на каждый сеанс сервера 1С одно)."
set_param shared_preload_libraries "plantuner,online_analyze" "Расширения 1С из сборки PostgreSQL-1C: plantuner (планирование с пустыми временными таблицами) и online_analyze (статистика временных таблиц сразу после заполнения)."
# параметры расширений видны только после их загрузки: перезапуск
systemctl restart postgresql.service
set_param plantuner.fix_empty_table on "plantuner: считать только что созданные пустые таблицы пустыми."
set_param online_analyze.enable on "online_analyze: включён (рекомендация 1С), работает только для временных таблиц, см. table_type."
set_param online_analyze.table_type temporary "online_analyze: только временные таблицы."
set_param online_analyze.verbose off "online_analyze: без сообщений в журнал."

# 4) swappiness
cur="$(sysctl -n vm.swappiness)"
ask "vm.swappiness (сейчас $cur)" 1
if [ "$REPLY" -ge 0 ] 2>/dev/null && [ "$REPLY" -le 100 ]; then
	# в контейнере (LXC) ядро общее и sysctl запрещён: только предупредить
	sysctl -q vm.swappiness="$REPLY" ||
		echo "   ! vm.swappiness не изменить (контейнер?): задайте на хосте" >&2
	echo "vm.swappiness = $REPLY" > /etc/sysctl.d/90-pgsql-1c.conf
fi

# 5) применить
systemctl restart postgresql.service
echo
echo "== $PGDATA/postgresql.auto.conf"
cat "$PGDATA/postgresql.auto.conf"
