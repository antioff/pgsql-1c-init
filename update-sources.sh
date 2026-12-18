#!/bin/sh -eu
# Проверить pgsql-1c-init на новые версии PostgreSQL-1C в ветке.
#
# Исходник пакета свой (pgsql-1c-init.sh в этом репозитории), скачивать
# нечего. Скрипт следит за тем, что меняется снаружи: какие серверы
# postgresqlNN-1C-server есть в ветке (apt-cache на этой машине, она на
# p11). Список проверенных версий хранится в spec (define tested_pg).
#  - новых версий нет: «already up to date»;
#  - появилась новая (например postgresql19-1C-server): печатает, что
#    проверить (параметры, удалённые или переименованные в новой версии,
#    см. раздел «Новая версия PostgreSQL» в README.md);
#  - с ключом -a: дописывает новые версии в tested_pg, поднимает Release,
#    добавляет запись в changelog (делать после проверки скрипта);
#  - с ключом -c (вместе с -a): ещё gear-commit, gear-create-tag и сборка
#    с выкладкой (~/claude-desktop/git/RPM/build-gear.sh).
#
# Запуск: ./update-sources.sh [-a [-c]]
ADD=0; COMMIT=0
for a in "$@"; do
	case "$a" in -a) ADD=1 ;; -c) COMMIT=1 ;; *) echo "usage: $0 [-a [-c]]" >&2; exit 2 ;; esac
done
G="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SPEC="$G/pgsql-1c-init.spec"
cd "$G"
if [ "$COMMIT" = 1 ] && [ -n "$(git status --porcelain)" ]; then
	echo "uncommitted changes in $G, commit them first" >&2
	exit 1
fi

TESTED="$(sed -n 's/^%define tested_pg //p' "$SPEC")"
BRANCH="$(apt-cache pkgnames postgresql | sed -n 's/^postgresql\([0-9][0-9]*\)-1C-server$/\1/p' | sort -n | tr '\n' ' ')"
echo "PostgreSQL-1C in branch: $BRANCH; tested: $TESTED"
NEW=""
for v in $BRANCH; do
	case " $TESTED " in *" $v "*) ;; *) NEW="$NEW $v" ;; esac
done
if [ -z "$NEW" ]; then
	echo "already up to date"
	exit 0
fi
echo "new PostgreSQL-1C:$NEW"
if [ "$ADD" = 0 ]; then
	echo "check pgsql-1c-init.sh with it (README.md, 'Новая версия PostgreSQL'), then: $0 -a [-c]"
	exit 0
fi

ALL="$(echo $TESTED $NEW | tr ' ' '\n' | sort -n | tr '\n' ' ' | sed 's/ $//')"
sed -i "s/^%define tested_pg .*/%define tested_pg $ALL/" "$SPEC"
N="$(sed -n 's/^Release: alt\([0-9]*\)$/\1/p' "$SPEC")"
sed -i "s/^Release: .*/Release: alt$((N + 1))/" "$SPEC"
add_changelog -e "- checked with PostgreSQL-1C$NEW" "$SPEC"
echo "tested_pg: $ALL"

if [ "$COMMIT" = 1 ]; then
	git add -A
	gear-commit --no-edit
	gear-create-tag
	"$G/../build-gear.sh" pgsql-1c-init
else
	echo "next: git add -A && gear-commit && gear-create-tag && ../build-gear.sh pgsql-1c-init"
fi
