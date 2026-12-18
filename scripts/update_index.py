#!/usr/bin/env python3
"""
update_index.py — переносит defaultGameData из старого index.html
в новый шаблон jepoa.html и сохраняет обновлённый index.html.

Использование:
  python3 update_index.py old_index.html jepoa.html -o index_new.html
"""
import json
import re
import sys
from pathlib import Path

MARKER = re.compile(r'const\s+defaultGameData\s*=\s*')


def extract_data(html: str):
    """Достаёт defaultGameData из старого index.html (там строгий JSON)."""
    m = MARKER.search(html)
    if not m:
        raise ValueError("В старом файле не найден блок 'const defaultGameData = ...'")
    start = m.end()
    data, _ = json.JSONDecoder().raw_decode(html, start)
    return data


def find_matching_brace(html: str, open_pos: int) -> int:
    """
    Начиная с позиции open_pos (где должен быть '{'), находит позицию
    закрывающей '}' с учётом вложенности, строк и экранирования.
    Возвращает индекс сразу после закрывающей '}'.
    """
    i = open_pos
    n = len(html)
    while i < n and html[i].isspace():
        i += 1
    if i >= n or html[i] != '{':
        raise ValueError("Ожидалась открывающая фигурная скобка после '='")

    depth = 0
    in_str = None       # '"' | "'" | '`' | None
    escaped = False

    while i < n:
        ch = html[i]
        if in_str is not None:
            if escaped:
                escaped = False
            elif ch == '\\':
                escaped = True
            elif ch == in_str:
                in_str = None
        else:
            if ch in ('"', "'", '`'):
                in_str = ch
            elif ch == '{':
                depth += 1
            elif ch == '}':
                depth -= 1
                if depth == 0:
                    return i + 1
        i += 1

    raise ValueError("Не найдена закрывающая '}' для defaultGameData")


def format_js_object(data) -> str:
    """
    Форматирует объект как JSON с отступом 4, а затем добавляет 8 пробелов
    к строкам после первой, чтобы вписаться в шаблон (const на 8 пробелах).
    """
    payload = json.dumps(data, ensure_ascii=False, indent=4)
    lines = payload.splitlines()
    if len(lines) == 1:
        return payload
    return '\n'.join([lines[0]] + ['        ' + ln for ln in lines[1:]])


def replace_data(template_html: str, data) -> str:
    """Заменяет defaultGameData в шаблоне на новые данные (без парсинга шаблона как JSON)."""
    m = MARKER.search(template_html)
    if not m:
        raise ValueError("В шаблоне не найден блок 'const defaultGameData = ...'")
    start = m.end()
    end = find_matching_brace(template_html, start)
    payload = format_js_object(data)
    return template_html[:start] + payload + template_html[end:]


def normalize(data):
    data.setdefault("timer", 30)
    if not isinstance(data.get("categories"), list):
        data["categories"] = []

    for cat in data["categories"]:
        if not isinstance(cat, dict):
            continue
        cat.setdefault("name", "Без названия")
        if not isinstance(cat.get("questions"), list):
            cat["questions"] = []

        for q in cat["questions"]:
            if not isinstance(q, dict):
                continue
            q.setdefault("type", "classic")
            q.setdefault("value", 100)
            try:
                q["value"] = int(q["value"])
            except Exception:
                q["value"] = 100
            q.setdefault("clue", "")
            q.setdefault("answer", "")
            if not isinstance(q["answer"], str):
                q["answer"] = str(q["answer"])
            if not isinstance(q.get("options"), list):
                q["options"] = ["", "", "", ""]
            while len(q["options"]) < 4:
                q["options"].append("")
            q.setdefault("correctIndex", 0)
            q.setdefault("mediaType", "none")
            q.setdefault("mediaUrl", "")
            q.setdefault("answerMediaType", "none")
            q.setdefault("answerMediaUrl", "")

        cat["questions"].sort(key=lambda x: int(x.get("value", 0)))

    return data


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        print("Использование: python3 update_index.py old_index.html jepoa.html [-o output.html]")
        sys.exit(1)

    old_path = Path(args[0])
    tpl_path = Path(args[1])

    out_path = Path("index.html")
    if "-o" in args:
        idx = args.index("-o")
        if idx + 1 < len(args):
            out_path = Path(args[idx + 1])

    old_html = old_path.read_text(encoding="utf-8")
    tpl_html = tpl_path.read_text(encoding="utf-8")

    data = normalize(extract_data(old_html))
    new_html = replace_data(tpl_html, data)

    out_path.write_text(new_html, encoding="utf-8")
    total_q = sum(len(c.get("questions", [])) for c in data.get("categories", []))
    print(f"✅ Готово: {out_path.resolve()}")
    print(f"   Категорий: {len(data.get('categories', []))}, вопросов: {total_q}")


if __name__ == "__main__":
    main()
