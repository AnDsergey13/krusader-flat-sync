#!/bin/bash

# 1. Среда и зависимости
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# Функция выбора диалогового окна (KDialog или Zenity)
msg() {
    if command -v kdialog >/dev/null; then
        kdialog "$@"
    elif command -v zenity >/dev/null; then
        # Адаптация kdialog-синтаксиса под zenity
        case "$1" in
            --error) zenity --error --text="$2" ;;
            --yesno) zenity --question --text="$2" ;;
            --msgbox) zenity --info --text="$2" ;;
            --passivepopup) zenity --notification --text="$2" ;;
        esac
    else
        echo "$2" >> "/tmp/krusader_script_fallback.log"
    fi
}

# 2. Проверка входных данных
if [ -z "$1" ] || [ -z "$2" ]; then
    msg --error "Скрипт не получил пути от Krusader.\nПроверьте: /home/jon/Work/Scripts/Krusader_flat_diff.sh %aPath% %oPath%"
    exit 1
fi

REAL_L=$(realpath "$1")
REAL_R=$(realpath "$2")

[ ! -d "$REAL_L" ] || [ ! -d "$REAL_R" ] && { msg --error "Одна из папок не существует или недоступна."; exit 1; }

# 3. Изоляция сессии
SESSION_ID="flat_$(date +%s)_$RANDOM"
TEMP_BASE="/tmp/kru_sync_$SESSION_ID"
FLAT_L="$TEMP_BASE/L"
FLAT_R="$TEMP_BASE/R"

# Авто-очистка при любом выходе
cleanup() { rm -rf "$TEMP_BASE"; }
trap cleanup EXIT

mkdir -p "$FLAT_L" "$FLAT_R" || { msg --error "Нет прав на запись в /tmp"; exit 1; }

# 4. Создание карты индексов (Использование ассоциативных массивов Bash 4+)
declare -A MAP_L
declare -A MAP_R

# Функция индексации с защитой от спецсимволов
index_dir() {
    local src="$1"
    local dst="$2"
    local side="$3"
    
    # Используем find с -print0 для безопасной обработки имен с любыми символами
    while IFS= read -r -d '' file; do
        local name=$(basename "$file")
        ln -sf "$file" "$dst/$name"
        if [ "$side" == "L" ]; then MAP_L["$name"]="$file"; else MAP_R["$name"]="$file"; fi
    done < <(find "$src" -type f -print0)
}

index_dir "$REAL_L" "$FLAT_L" "L"
index_dir "$REAL_R" "$FLAT_R" "R"

# Принудительная синхронизация ФС
sync

# 5. Интерактив
krusader --left "$FLAT_L" --right "$FLAT_R" &

if msg --yesno "Сравнение завершено?\n\nНажмите 'Да' для применения изменений (копирование/удаление).\nНажмите 'Нет' для безопасного выхода без изменений."; then
    
    # 6. Фаза применения (Атомарные проверки)
    
    # Обработка удалений
    for name in "${!MAP_L[@]}"; do
        if [ ! -e "$FLAT_L/$name" ]; then [ -f "${MAP_L[$name]}" ] && rm "${MAP_L[$name]}"; fi
    done
    for name in "${!MAP_R[@]}"; do
        if [ ! -e "$FLAT_R/$name" ]; then [ -f "${MAP_R[$name]}" ] && rm "${MAP_R[$name]}"; fi
    done

    # Обработка копирования (Новые файлы)
    # Используем find для перебора созданных Krusader-ом файлов/ссылок
    find "$FLAT_R" -maxdepth 1 -type l -o -type f | while read -r item; do
        fname=$(basename "$item")
        if [[ -z "${MAP_R[$fname]}" ]]; then
            # Если это симлинк (копия из левой панели), берем оригинал
            if [ -L "$item" ]; then
                target=$(readlink -f "$item")
                cp -p "$target" "$REAL_R/"
            else
                # Если это новый физический файл
                cp -p "$item" "$REAL_R/"
            fi
        fi
    done

    find "$FLAT_L" -maxdepth 1 -type l -o -type f | while read -r item; do
        fname=$(basename "$item")
        if [[ -z "${MAP_L[$fname]}" ]]; then
            if [ -L "$item" ]; then
                target=$(readlink -f "$item")
                cp -p "$target" "$REAL_L/"
            else
                cp -p "$item" "$REAL_L/"
            fi
        fi
    done

    msg --msgbox "Синхронизация успешно завершена."
else
    msg --passivepopup "Изменения отменены пользователем."
fi