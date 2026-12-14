#!/bin/bash

# Проверка, установлен ли ffmpeg
if ! command -v ffmpeg &> /dev/null; then
    echo "Ошибка: ffmpeg не установлен."
    echo "Установите его: sudo apt install ffmpeg (Linux) или brew install ffmpeg (Mac)."
    exit 1
fi

# Список расширений для поиска (регистронезависимо)
shopt -s nullglob nocaseglob
files=()
for ext in mkv avi mov flv wmv webm m4v mpg mpeg ts mts 3gp; do
    for f in *."$ext"; do
        files+=("$f")
    done
done
shopt -u nullglob nocaseglob

if [ ${#files[@]} -eq 0 ]; then
    echo "Не найдено видеофайлов для конвертации в текущей папке."
    exit 0
fi

echo "Найдено файлов: ${#files[@]}"
echo "----------------------------------------"

for file in "${files[@]}"; do
    base="${file%.*}"
    output="${base}.mp4"
    
    # Защита от перезаписи, если файл уже существует
    if [ -f "$output" ]; then
        echo "⚠️  Файл $output уже существует, пропускаю $file"
        echo "----------------------------------------"
        continue
    fi

    echo "Конвертирую: $file -> $output"
    
    # Конвертация:
    # -c:v libx264 (видео H.264)
    # -crf 23 (хорошее качество)
    # -preset fast (быстрая конвертация)
    # -c:a aac (аудио AAC)
    # -movflags +faststart (быстрый старт в браузере)
    # -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" (исправляет нечетное разрешение старых AVI)
    ffmpeg -i "$file" -c:v libx264 -crf 23 -preset fast -c:a aac -movflags +faststart -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" -y "$output"
    
    if [ $? -eq 0 ]; then
        echo "✅ Готово: $output"
    else
        echo "❌ Ошибка при конвертации $file"
    fi
    echo "----------------------------------------"
done

echo "Все файлы обработаны."
