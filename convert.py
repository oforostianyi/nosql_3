"""Конвертація файлів MovieLens 1M (.dat) у CSV для завантаження в Neo4j.

Вихідні файли лежать у ml-1m/, мають роздільник :: і кодування Latin-1.
Результат — import/*.csv з роздільником , у UTF-8, готові для LOAD CSV.

Запуск: python3 convert.py
"""

import csv
import re
from pathlib import Path

SRC = Path('ml-1m')
DST = Path('import')

# Рік випуску стоїть у кінці назви у дужках, напр. "Toy Story (1995)"
YEAR_RE = re.compile(r'\s*\((\d{4})\)\s*$')


def convert_movies() -> set[int]:
    """movies.dat -> movies.csv. Повертає множину movieId.

    Назву очищаємо від року, рік виносимо в окрему колонку —
    так зручніше фільтрувати фільми за роком у запитах.
    """
    movie_ids = set()
    with open(SRC / 'movies.dat', encoding='latin-1') as f_in, \
         open(DST / 'movies.csv', 'w', newline='', encoding='utf-8') as f_out:
        writer = csv.writer(f_out)
        writer.writerow(['movieId', 'title', 'year', 'genres'])
        for line in f_in:
            movie_id, title, genres = line.strip().split('::')
            match = YEAR_RE.search(title)
            if match:
                year = match.group(1)
                title = title[:match.start()].strip()
            else:
                year = ''  # кілька назв без року — лишаємо як є
            writer.writerow([movie_id, title, year, genres])
            movie_ids.add(int(movie_id))
    return movie_ids


def convert_users() -> None:
    """users.dat -> users.csv. Поштовий індекс не потрібен для графа."""
    with open(SRC / 'users.dat', encoding='latin-1') as f_in, \
         open(DST / 'users.csv', 'w', newline='', encoding='utf-8') as f_out:
        writer = csv.writer(f_out)
        writer.writerow(['userId', 'gender', 'age', 'occupation'])
        for line in f_in:
            parts = line.strip().split('::')
            writer.writerow(parts[:4])


def convert_ratings(movie_ids: set[int]) -> tuple[int, int]:
    """ratings.dat -> ratings.csv. Повертає (кількість оцінок, пропущено).

    У датасеті є оцінки фільмів, яких немає у movies.dat (дублі та тестові
    записи). Такі рядки пропускаємо, інакше ребра не матимуть куди вести.
    """
    total = skipped = 0
    with open(SRC / 'ratings.dat', encoding='latin-1') as f_in, \
         open(DST / 'ratings.csv', 'w', newline='', encoding='utf-8') as f_out:
        writer = csv.writer(f_out)
        writer.writerow(['userId', 'movieId', 'rating', 'timestamp'])
        for line in f_in:
            user_id, movie_id, rating, timestamp = line.strip().split('::')
            total += 1
            if int(movie_id) not in movie_ids:
                skipped += 1
                continue
            writer.writerow([user_id, movie_id, rating, timestamp])
    return total, skipped


def main() -> None:
    DST.mkdir(exist_ok=True)
    movie_ids = convert_movies()
    convert_users()
    total, skipped = convert_ratings(movie_ids)
    print(f'Фільмів: {len(movie_ids)}')
    print(f'Оцінок у файлі: {total}, пропущено (немає такого фільму): {skipped}')
    print(f'Оцінок записано: {total - skipped}')


if __name__ == '__main__':
    main()
