// ============================================================
// Частина 3. Шість запитів зростаючої складності
// Запуск: docker exec -i neo4j_movielens cypher-shell \
//           -u neo4j -p password123 < queries/part3.cypher
// ============================================================

// ------------------------------------------------------------
// Запит 1. Фільми жанру Thriller із середнім рейтингом > 4.0.
// Спочатку звужуємо вибірку через жанр (індекс по Genre.name),
// потім агрегуємо оцінки лише цих фільмів.
// ------------------------------------------------------------
MATCH (m:Movie)-[:HAS_GENRE]->(g:Genre {name: 'Thriller'})
MATCH (m)<-[r:RATED]-()
WITH m, avg(r.rating) AS avgRating, count(r) AS ratingsCount
WHERE avgRating > 4.0
RETURN m.movieId, m.title, m.year,
       round(avgRating, 2) AS avgRating, ratingsCount
ORDER BY avgRating DESC, ratingsCount DESC;

// ------------------------------------------------------------
// Запит 2. Користувачі, які поставили "5" більш ніж 50 фільмам.
// Фільтр по властивості ребра rating = 5 працює через індекс
// rated_rating, створений у частині 2.
// ------------------------------------------------------------
MATCH (u:User)-[r:RATED {rating: 5}]->(m:Movie)
WITH u, count(m) AS fives
WHERE fives > 50
RETURN u.userId, u.gender, u.age, fives
ORDER BY fives DESC;

// ------------------------------------------------------------
// Запит 3. Фільми, які користувачі 1 і 2 обидва оцінили на 4+.
// Це перетин двох наборів: граф сам знаходить спільний фільм
// як вузол, у який сходяться обидва ребра.
// ------------------------------------------------------------
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.movieId, m.title, m.year,
       r1.rating AS ratingUser1, r2.rating AS ratingUser2
ORDER BY m.title;

// ------------------------------------------------------------
// Запит 4. Жанри, чиї фільми стабільно отримують високі оцінки:
// середній рейтинг і кількість оцінок по кожному жанру.
// Кількість оцінок показує, наскільки надійний середній бал.
// ------------------------------------------------------------
MATCH (g:Genre)<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-()
WITH g, avg(r.rating) AS avgRating, count(r) AS ratingsCount
RETURN g.name, round(avgRating, 2) AS avgRating, ratingsCount
ORDER BY avgRating DESC;

// ------------------------------------------------------------
// Запит 5. Рекомендації для користувача 1: "користувачі зі
// схожими смаками також дивилися".
// Крок 1: шукаємо "сусідів" — тих, хто разом зі мною високо
//         оцінив спільні фільми. Схожість = кількість спільних
//         високих оцінок; беремо 20 найближчих.
// Крок 2: з їхніх високих оцінок відкидаємо те, я вже дивився,
//         і ранжуємо за кількістю сусідів, яким фільм сподобався.
// ------------------------------------------------------------
MATCH (me:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4
WITH me, other, count(m) AS commonMovies
ORDER BY commonMovies DESC
LIMIT 20
MATCH (other)-[r:RATED]->(rec:Movie)
WHERE r.rating >= 4 AND NOT (me)-[:RATED]->(rec)
WITH rec, count(DISTINCT other) AS likedBy, avg(r.rating) AS avgRating
RETURN rec.movieId, rec.title, rec.year, likedBy,
       round(avgRating, 2) AS avgRating
ORDER BY likedBy DESC, avgRating DESC
LIMIT 10;

// ------------------------------------------------------------
// Запит 6. Найкоротший ланцюжок між користувачами 1 і 2
// через спільні фільми. shortestPath сам шукає мінімальний
// обхід; обмеження *..6 страхує від занадто довгих пошуків.
// Ланцюжок чергується: користувач -> фільм -> користувач...
// ------------------------------------------------------------
MATCH (u1:User {userId: 1}), (u2:User {userId: 2})
MATCH p = shortestPath((u1)-[:RATED*..6]-(u2))
RETURN length(p) AS hops,
       [n IN nodes(p) |
         CASE WHEN n:User THEN 'User ' + toString(n.userId)
              ELSE n.title END] AS chain;

// ------------------------------------------------------------
// Запит 6б. Той самий пошук для пари, у якої немає жодного
// спільного фільму: користувачі 1 і 46. Таких користувачів для
// userId 1 лише 140 з 6039, тому шлях довжини 4 - рідкість.
// ------------------------------------------------------------
MATCH (u1:User {userId: 1}), (u2:User {userId: 46})
MATCH p = shortestPath((u1)-[:RATED*..6]-(u2))
RETURN length(p) AS hops,
       [n IN nodes(p) |
         CASE WHEN n:User THEN 'User ' + toString(n.userId)
              ELSE n.title END] AS chain;
