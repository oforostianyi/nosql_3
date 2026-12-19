// ============================================================
// Частина 2. Завантаження даних MovieLens 1M у Neo4j
// Файли лежать у import/ (контейнер бачить їх як file:///...)
// Запуск: docker exec -i neo4j_movielens cypher-shell \
//           -u neo4j -p password123 < queries/part2_load.cypher
// ============================================================

// ------------------------------------------------------------
// 1. Обмеження унікальності. Вони одночасно створюють індекси,
//    тому MERGE нижче знаходить вузли миттєво, а не сканує всіх.
//    Створюємо ДО завантаження ребер — це головне прискорення.
// ------------------------------------------------------------
CREATE CONSTRAINT user_id IF NOT EXISTS
FOR (u:User) REQUIRE u.userId IS UNIQUE;

CREATE CONSTRAINT movie_id IF NOT EXISTS
FOR (m:Movie) REQUIRE m.movieId IS UNIQUE;

CREATE CONSTRAINT genre_name IF NOT EXISTS
FOR (g:Genre) REQUIRE g.name IS UNIQUE;

// ------------------------------------------------------------
// 2. Користувачі (6040 рядків — одна транзакція впорається).
//    MERGE замість CREATE: повторний запуск не наробить дублів.
//    age та occupation лишаємо кодами, як у датасеті
//    (розшифровка кодів — у README).
// ------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender = row.gender,
    u.age = toInteger(row.age),
    u.occupation = toInteger(row.occupation);

// ------------------------------------------------------------
// 3. Фільми (3883 рядки). Рік уже винесений окремо конвертером.
//    Жанри розбиваємо split() по '|' і кожен жанр стає вузлом
//    Genre, до якого веде ребро HAS_GENRE. MERGE по імені жанру
//    гарантує, що "Comedy" — один вузол на всі фільми.
// ------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = row.title,
    m.year = toInteger(row.year)
WITH m, row
UNWIND split(row.genres, '|') AS genreName
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);

// ------------------------------------------------------------
// 4. Індекс на оцінку в ребрі RATED. Не обов'язковий для
//    завантаження, але прискорює запит 2 частини 3
//    (пошук усіх оцінок "5" без обходу всіх ребер підряд).
// ------------------------------------------------------------
CREATE INDEX rated_rating IF NOT EXISTS
FOR ()-[r:RATED]-() ON (r.rating);

// ------------------------------------------------------------
// 5. Оцінки — 1 000 209 ребер. Однією транзакцією таке грузити
//    не можна: впаде по пам'яті або таймауту. apoc.periodic.iterate
//    читає CSV зовнішнім запитом і виконує внутрішній батчами
//    по 10 000 рядків, кожен батч — окрема транзакція.
//    parallel: false — вузли вже створені, але тіло все одно
//    використовує MERGE для ребра (захист від дублів при
//    повторному запуску), тож паралелити не варто.
//    MATCH (а не MERGE) для вузлів: вони вже існують,
//    зайвий MERGE лише сповільнив би кожен рядок.
// ------------------------------------------------------------
CALL apoc.periodic.iterate(
  'LOAD CSV WITH HEADERS FROM "file:///ratings.csv" AS row RETURN row',
  'MATCH (u:User {userId: toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating = toInteger(row.rating),
       r.timestamp = toInteger(row.timestamp)',
  {batchSize: 10000, parallel: false}
)
YIELD batches, total, timeTaken, committedOperations, failedOperations, failedBatches, errorMessages
RETURN batches, total, timeTaken, committedOperations, failedOperations, failedBatches, errorMessages;

// ------------------------------------------------------------
// 6. Перевірка: скільки всього завантажилось
// ------------------------------------------------------------
MATCH (u:User) RETURN count(u) AS users;
MATCH (m:Movie) RETURN count(m) AS movies;
MATCH (g:Genre) RETURN count(g) AS genres;
MATCH ()-[r:RATED]->() RETURN count(r) AS ratings;
MATCH ()-[r:HAS_GENRE]->() RETURN count(r) AS hasGenre;
