#!/bin/bash

# Проверка, установлен ли ffmpeg
if ! command -v ffmpeg &> /dev/null; then
    echo "Ошибка: ffmpeg не установлен."
    echo "Установите его: sudo apt install ffmpeg (Linux) или brew install ffmpeg (Mac)."
    exit 1
fi

# Ищем все .mkv файлы в текущей папке
shopt -s nullglob
files=(*.mkv)
shopt -u nullglob

if [ ${#files[@]} -eq 0 ]; then
    echo "В этой папке нет .mkv файлов."
    exit 0
fi

for file in "${files[@]}"; do
    base="${file%.*}"
    output="${base}.mp4"
    
    echo "Конвертирую: $file -> $output"
    
    # Конвертация:
    # -c:v libx264 (видео H.264 — работает везде)
    # -c:a aac (аудио AAC — работает везде)
    # -movflags +faststart (позволяет видео начинать играть до полной загрузки)
    ffmpeg -i "$file" -c:v libx264 -crf 23 -c:a aac -movflags +faststart -y "$output"
    
    if [ $? -eq 0 ]; then
        echo "✅ Готово: $output"
    else
        echo "❌ Ошибка при конвертации $file"
    fi
    echo "----------------------------------------"
done

echo "Все файлы обработаны."
