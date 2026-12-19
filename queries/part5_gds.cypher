// ============================================================
// Частина 5. Алгоритми GDS: PageRank, Louvain, Dijkstra
// (додаткова частина)
//
// Важливо про оптимізацію. Запити "в лоб" з'єднують усі
// трійки "фільм - користувач - фільм" (або "користувач - фільм -
// користувач") через спільні високі оцінки. Для порогу >= 4 це
// ~60 млн рядків з'єднання для фільмів і ~191 млн для користувачів
// (пораховано окремо по CSV). Одна транзакція стільки не потягне.
// Тому:
//   1) поріг піднято до = 5 (завдання це дозволяє): 9.9 млн і
//      47.1 млн рядків з'єднання, з них різних пар 1.69 млн
//      (фільми) і 11.65 млн (користувачі);
//   2) перед з'єднанням відсіюємо вузли, які не можуть дати
//      пару з вагою >= 33 (фільми) або >= 32 (користувачі).
//      Вага пари - кількість спільних п'ятірок, тож вона не
//      більша за кількість п'ятірок у кожного з учасників.
//      33 і 32 - вага 50000-ї пари в топ-50000 (пораховано по
//      CSV). Після відсіювання лишається 7.9 млн і 23.7 млн
//      рядків з'єднання. Топ-50000 виходить той самий, що й при
//      повному переборі з = 5, з однією поправкою: пар з вагою
//      рівно на межі більше, ніж влазить у ліміт (50705 і 50401
//      пар з вагою >= 33 і >= 32), тож яку частину з них візьме
//      LIMIT, вирішує база.
// ============================================================

// ------------------------------------------------------------
// 5.1. PageRank на графі фільмів
// ------------------------------------------------------------

// Крок 0. Тимчасовий лейбл для фільмів, що мають >= 33 п'ятірки.
MATCH (m:Movie)<-[r:RATED {rating: 5}]-()
WITH m, count(r) AS fives
WHERE fives >= 33
SET m:TmpActive;

// Крок 1. Матеріалізуємо ребра фільм-фільм: вага = скільки
// користувачів поставили обом фільмам 5. id(m1) < id(m2),
// щоб кожна пара рахувалась один раз. Беремо топ-50000.
MATCH (m1:TmpActive)<-[r1:RATED {rating: 5}]-(u:User)-[r2:RATED {rating: 5}]->(m2:TmpActive)
WHERE id(m1) < id(m2)
WITH m1, m2, count(u) AS weight
ORDER BY weight DESC
LIMIT 50000
MERGE (m1)-[co:CO_RATED]-(m2)
SET co.weight = weight;

MATCH (m:TmpActive) REMOVE m:TmpActive;

// Крок 2. Проєкція в пам'ять GDS. UNDIRECTED — бо зв'язок
// "подобається одним людям" симетричний. weight — вага ребра.
CALL gds.graph.project(
  'movieGraph',
  'Movie',
  { CO_RATED: { orientation: 'UNDIRECTED', properties: 'weight' } }
)
YIELD graphName, nodeCount, relationshipCount;

// Крок 3. PageRank. Класичні параметри: 20 ітерацій,
// damping 0.85. Вага ребра враховується: сильніший зв'язок
// передає більше "рангу".
CALL gds.pageRank.stream(
  'movieGraph',
  { relationshipWeightProperty: 'weight', maxIterations: 20, dampingFactor: 0.85 }
)
YIELD nodeId, score
WITH gds.util.asNode(nodeId) AS m, score
ORDER BY score DESC
LIMIT 15
RETURN m.movieId, m.title, m.year, round(score, 3) AS pageRank;

// Крок 4. Прибираємо проєкцію і тимчасові ребра.
CALL gds.graph.drop('movieGraph');
MATCH ()-[co:CO_RATED]-() DELETE co;

// ------------------------------------------------------------
// 5.2. Louvain — спільноти користувачів
// ------------------------------------------------------------

// Крок 0. Тимчасовий лейбл для користувачів із >= 32 п'ятірками.
MATCH (u:User)-[r:RATED {rating: 5}]->()
WITH u, count(r) AS fives
WHERE fives >= 32
SET u:TmpActive;

// Крок 1. Ребра користувач-користувач: вага = скільки фільмів
// обидва оцінили на 5. Топ-50000 найсильніших пар.
MATCH (u1:TmpActive)-[r1:RATED {rating: 5}]->(m:Movie)<-[r2:RATED {rating: 5}]-(u2:TmpActive)
WHERE id(u1) < id(u2)
WITH u1, u2, count(m) AS weight
ORDER BY weight DESC
LIMIT 50000
MERGE (u1)-[sim:SIMILAR]-(u2)
SET sim.weight = weight;

MATCH (u:TmpActive) REMOVE u:TmpActive;

// Крок 2. Проєкція.
CALL gds.graph.project(
  'userSimilarity',
  'User',
  { SIMILAR: { orientation: 'UNDIRECTED', properties: 'weight' } }
)
YIELD graphName, nodeCount, relationshipCount;

// Крок 3. Louvain. write одразу записує номер спільноти
// у властивість community кожного вузла User — далі це
// зручно для аналізу жанрів. modularity — якість розбиття.
CALL gds.louvain.write(
  'userSimilarity',
  { relationshipWeightProperty: 'weight', writeProperty: 'community' }
)
YIELD communityCount, modularity, ranLevels, nodePropertiesWritten;

// Крок 3а. Розміри кластерів: 10 найбільших.
MATCH (u:User)
WHERE u.community IS NOT NULL
WITH u.community AS community, count(u) AS members
ORDER BY members DESC
LIMIT 10
RETURN community, members;

// Крок 3б. Для 10 найбільших спільнот — топ-3 жанри
// за п'ятірками їхніх учасників.
MATCH (u:User)
WHERE u.community IS NOT NULL
WITH u.community AS community, count(u) AS members
ORDER BY members DESC
LIMIT 10
MATCH (u:User {community: community})-[r:RATED {rating: 5}]->(m:Movie)-[:HAS_GENRE]->(g:Genre)
WITH community, members, g.name AS genre, count(r) AS genreCount
ORDER BY community, genreCount DESC
WITH community, members, collect(genre + ' (' + toString(genreCount) + ')')[0..3] AS topGenres
RETURN community, members, topGenres;

// Крок 3в. Частка кожного жанру серед п'ятірок трьох найбільших
// спільнот (у відсотках від усіх жанрових позначок цих п'ятірок).
// Абсолютні числа залежать від розміру спільноти, тому
// порівнюємо частки. З цього запиту взято таблицю в README.
MATCH (u:User)
WHERE u.community IS NOT NULL
WITH u.community AS community, count(u) AS members
ORDER BY members DESC
LIMIT 3
MATCH (u:User {community: community})-[r:RATED {rating: 5}]->(m:Movie)-[:HAS_GENRE]->(g:Genre)
WITH community, members, g.name AS genre, count(*) AS n
WITH community, members, collect({genre: genre, n: n}) AS rows, sum(n) AS total
UNWIND rows AS row
RETURN community, members, row.genre AS genre,
       round(100.0 * row.n / total, 1) AS sharePct
ORDER BY members DESC, sharePct DESC;

// Крок 3г. Хто входить у три найбільші спільноти: частка жінок
// і середній код віку (коди віку пояснено в README, частина 1).
MATCH (u:User)
WHERE u.community IS NOT NULL
WITH u.community AS community, collect(u) AS members
ORDER BY size(members) DESC
LIMIT 3
UNWIND members AS u
WITH community, count(u) AS size,
     round(100.0 * sum(CASE WHEN u.gender = 'F' THEN 1 ELSE 0 END) / count(u), 1) AS femalePct,
     round(avg(u.age), 1) AS avgAgeCode
RETURN community, size, femalePct, avgAgeCode
ORDER BY size DESC;

// Крок 3д. Візуалізація для скриншоту. Neo4j Browser фарбує
// вузли за мітками, тому тимчасово ставимо мітку з номером
// спільноти (C4168, C5681, C4343; номери можуть бути іншими
// при новому запуску Louvain), показуємо ребра між ними
// і прибираємо мітки.
MATCH (u:User) WHERE u.community = 4168 SET u:C4168;
MATCH (u:User) WHERE u.community = 5681 SET u:C5681;
MATCH (u:User) WHERE u.community = 4343 SET u:C4343;

MATCH (u:User)-[s:SIMILAR]-(v:User)
WHERE (u:C4168 OR u:C5681 OR u:C4343) AND (v:C4168 OR v:C5681 OR v:C4343)
RETURN u, s, v
LIMIT 250;

MATCH (u:User) REMOVE u:C4168, u:C5681, u:C4343;

// Проєкцію userSimilarity і ребра SIMILAR поки НЕ чіпаємо —
// вони потрібні для 5.3. Приберемо в кінці.

// ------------------------------------------------------------
// 5.3. Dijkstra — найкоротший шлях між користувачами
// ------------------------------------------------------------

// Крок 1. Та сама проєкція під ім'ям userGraph.
CALL gds.graph.project(
  'userGraph',
  'User',
  { SIMILAR: { orientation: 'UNDIRECTED', properties: 'weight' } }
)
YIELD graphName, nodeCount, relationshipCount;

// Крок 2. Шлях між конкретною парою. Вагу ребра свідомо НЕ
// використовуємо як вартість: weight — це кількість спільних
// п'ятірок, і Дейкстра з такою "вартістю" шукав би шлях через
// НАЙСЛАБШІ зв'язки. Для "ланцюжка знайомств" природна ціна
// одного кроку = 1, тобто шукаємо мінімальну кількість хопів.
MATCH (u1:User {userId: 4169}), (u2:User {userId: 1680})
CALL gds.shortestPath.dijkstra.stream(
  'userGraph',
  { sourceNode: u1, targetNode: u2 }
)
YIELD totalCost, nodeIds, path
RETURN totalCost AS hops,
       [n IN nodes(path) | n.userId] AS userChain;

// Крок 2а. Пара зі скриншоту: 284 і 1561. Шляхів однакової
// довжини може бути кілька, тож проміжні користувачі між
// запусками можуть відрізнятися, а довжина - ні.
MATCH (u1:User {userId: 284}), (u2:User {userId: 1561})
CALL gds.shortestPath.dijkstra.stream(
  'userGraph',
  { sourceNode: u1, targetNode: u2 }
)
YIELD totalCost, path
RETURN totalCost AS hops,
       [n IN nodes(path) | n.userId] AS userChain;

// Крок 2в. Той самий Dijkstra для скриншоту: повертаємо path,
// і Neo4j Browser малює його як граф. GDS віддає шлях
// "віртуальними" ребрами з типом PATH_0, а вузли справжні.
// Щоб Browser не домальовував між вузлами ще й ребра SIMILAR,
// у ньому вимкнено "Connect result nodes" (:config autoComplete: false),
// а щоб на вузлах були номери користувачів:
// :style node.User { caption: '{userId}'; }
MATCH (u1:User {userId: 284}), (u2:User {userId: 1561})
CALL gds.shortestPath.dijkstra.stream(
  'userGraph',
  { sourceNode: u1, targetNode: u2 }
)
YIELD totalCost, path
RETURN totalCost, path;

// Крок 2б. Чи всі користувачі з ребрами SIMILAR пов'язані між
// собою. WCC рахує окремі "острови" графа. Якщо всі 1472 активні
// користувачі в одному острові, то між будь-якими двома з них
// шлях є, і випадкові пари нижче завжди дадуть відповідь.
CALL gds.wcc.stats('userGraph')
YIELD componentCount, componentDistribution
RETURN componentCount, componentDistribution.max AS biggestComponent;

// Крок 3. Ще кілька пар + середня довжина на випадковій
// вибірці з 10 пар серед користувачів, що мають ребра SIMILAR.
MATCH (u:User)-[:SIMILAR]-()
WITH collect(DISTINCT u) AS users
UNWIND users AS a
UNWIND users AS b
WITH a, b WHERE id(a) < id(b)
WITH a, b, rand() AS r
ORDER BY r
LIMIT 10
CALL gds.shortestPath.dijkstra.stream(
  'userGraph',
  { sourceNode: a, targetNode: b }
)
YIELD totalCost
RETURN a.userId AS fromUser, b.userId AS toUser, totalCost AS hops;

// Крок 4. Прибирання: проєкції та тимчасові ребра SIMILAR.
// Властивість community на User лишаємо — вона корисна
// для подальших досліджень у браузері.
CALL gds.graph.drop('userGraph');
CALL gds.graph.drop('userSimilarity');
MATCH ()-[sim:SIMILAR]-() DELETE sim;
