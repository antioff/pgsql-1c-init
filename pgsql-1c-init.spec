# pgsql-1c-init.spec - initial setup of PostgreSQL for 1C:Enterprise on
# ALT Linux p11 (AltLinux).
#
# NOTE (ASCII header): rpmbuild in ALT checks the beginning of a spec file
# and refuses it ("does not appear to be a specfile") when it contains
# non-ASCII bytes. This English header is therefore kept longer than 1 KiB
# and all detailed comments in Russian follow below it. Do not shorten it
# and do not put Russian text above the line of dashes.
#
# Package summary: one script, /usr/sbin/pgsql-1c-init. It creates the
# cluster with the ru_RU.UTF-8 locale when there is none yet, then sets
# PostgreSQL parameters recommended for 1C (memory, WAL, autovacuum,
# planner, plantuner and online_analyze from the 1C build of PostgreSQL)
# through ALTER SYSTEM, computed from RAM, CPU count and disk type, and
# vm.swappiness. Works with postgresql17-1C-server and
# postgresql18-1C-server from p11 (the server package is chosen by the
# administrator, so the dependency is a file one: /usr/bin/initdb).
#
# Build: gear --hasher -- hsh ~/hasher_p11 (see README.md in this repo).
# Maintainer notes and update procedure: README.md.
# -------------------------------------------------------------------------
# Пакет pgsql-1c-init: скрипт первичной настройки PostgreSQL под 1С.
# Чем отличается от прежней сборки 0.1-alt1 (только для postgresql14-1C):
#  - работает с postgresql17-1C и postgresql18-1C (серверный пакет ставит
#    администратор, поэтому зависимость по файлу initdb, а не по имени);
#  - скрипт переписан: кластер создаётся без временного правила в
#    sudoers (runuser), пароль postgres через --pwfile, вход по сокету
#    peer; числа сравниваются как числа (раньше как строки); убран
#    stats_temp_directory (его нет с PostgreSQL 15); добавлен
#    online_analyze для временных таблиц; ключ -y для настройки без
#    вопросов; скрипт лежит в /usr/sbin (запуск от root);
#  - лишние сообщения из post убраны.
# В комментариях spec не пишем знак процента: rpm раскрывает макросы и в них.

# версии PostgreSQL-1C из p11, на которые скрипт проверен (ведёт
# ./update-sources.sh: сообщает о новых версиях в ветке)
%define tested_pg 17 18

Name: pgsql-1c-init
Version: 0.2
Release: alt3
Summary: Initial setup of PostgreSQL (1C build) for 1C:Enterprise
License: GPL-2.0-or-later
Group: Databases
Url: https://its.1c.ru/db/metod8dev/content/5866/hdoc
Packager: antioff <nobody@altlinux.org>
BuildArch: noarch

Source0: %name.sh

# сервер PostgreSQL 1C (postgresql17-1C-server или postgresql18-1C-server)
Requires: /usr/bin/initdb /usr/bin/psql
Requires: util-linux procps

%description
pgsql-1c-init creates a PostgreSQL cluster with the ru_RU.UTF-8 locale if
there is none yet and sets parameters recommended for 1C:Enterprise
(memory, WAL, autovacuum, planner, plantuner and online_analyze) computed
from RAM, CPU count and disk type. For postgresql17-1C-server and
postgresql18-1C-server. Run as root: pgsql-1c-init [-y].

%install
install -pDm0755 %SOURCE0 %buildroot%_sbindir/%name

%files
%_sbindir/%name

%changelog
* Fri Dec 18 2026 antioff <nobody@altlinux.org> 0.2-alt3
- Fixed shared_preload_libraries (list was written as one name, server did not start).
- online_analyze.enable on (1C recommendation), sysctl failure in a
  container is a warning.

* Fri Dec 18 2026 antioff <nobody@altlinux.org> 0.2-alt1
- PostgreSQL 17-1C and 18-1C support, script rewritten (no sudoers hack,
  numeric comparisons, no stats_temp_directory, online_analyze, -y mode).
- Script moved to /usr/sbin/pgsql-1c-init.

* Sun Jan 15 2023 antioff <nobody@altlinux.org> 0.1-alt1
- Initial build.
