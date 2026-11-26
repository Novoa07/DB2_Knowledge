-- #####################################################################
-- EJERCICIO 3.1 — Ranking dentro de grupos
--
-- La vicepresidencia comercial quiere los 3 productos que más saldo
-- captan dentro de cada FAMILIA de productos, solo cuentas activas.
-- #####################################################################

-- MODELO (resuelto)
WITH captacion AS (
  SELECT f.id_producto  AS id_familia,
         f.nombre       AS familia,
         p.id_producto,
         p.nombre       AS producto,
         SUM(c.saldo)   AS saldo_captado,
         COUNT(*)       AS cuentas
    FROM cuenta c
    JOIN catalogo_producto p ON p.id_producto = c.id_producto
    JOIN catalogo_producto f ON f.id_producto = p.id_padre
   WHERE c.estado = 'ACTIVA'
   GROUP BY f.id_producto, f.nombre, p.id_producto, p.nombre
)
SELECT familia, producto, cuentas, ROUND(saldo_captado) AS saldo_captado, puesto
  FROM (SELECT v.*,
               DENSE_RANK() OVER (PARTITION BY id_familia
                                  ORDER BY saldo_captado DESC) AS puesto
          FROM captacion v)
 WHERE puesto <= 3
 ORDER BY familia, puesto;

--
--  PREGUNTA 3.1 — Cambie DENSE_RANK por RANK y luego por ROW_NUMBER.
--  Explique en qué se diferencian los tres cuando hay empates, y cuál
--  usaría usted para un "top 3" que debe devolver exactamente 3 filas.

--  ROW_NUMBER(): Asigna un número entero secuencial y unico a cada fila. Si hay empates en el ordenamiento,
--  los rompe de manera arbitraria (cada fila empatada recibe un número distinto).

--  RANK(): Asigna el mismo número de ranking a las filas que empatan, pero deja huecos en la secuencia posterior.
--  Por ejemplo, si dos productos empatan en primer lugar, la numeración sera: 1, 1, 3.

--  DENSE_RANK(): Tambien asigna el mismo número a los empates, pero no deja huecos en la secuencia. El orden para el caso anterior seria: 1, 1, 2.

--  Para un "top 3" exacto: Utilizaría ROW_NUMBER(). Al no repetir posiciones, garantiza que el 
--  resultado final devuelva exactamente 3 filas independientemente de si los saldos de los productos están empatados en el limite del corte.

--
--  ESCRIBA 3.1 — La misma consulta, pero mostrando además qué porcentaje
--  representa cada producto sobre el saldo total captado por su familia.
--  Use RATIO_TO_REPORT o una función de ventana con SUM() OVER.
--  Cuidado: el porcentaje debe ser sobre la familia COMPLETA, no sobre 
--  el top 3.

WITH captacion AS (
  SELECT f.id_producto  AS id_familia,
         f.nombre       AS familia,
         p.id_producto,
         p.nombre       AS producto,
         SUM(c.saldo)   AS saldo_captado,
         COUNT(*)       AS cuentas
    FROM cuenta c
    JOIN catalogo_producto p ON p.id_producto = c.id_producto
    JOIN catalogo_producto f ON f.id_producto = p.id_padre
   WHERE c.estado = 'ACTIVA'
   GROUP BY f.id_producto, f.nombre, p.id_producto, p.nombre
),
-- Esta es una CTE para calcular el ratio sobre la familia total antes de filtrar
calculo_porcentaje AS (
    SELECT c.*,
           ROW_NUMBER() OVER (PARTITION BY id_familia ORDER BY saldo_captado DESC) AS puesto,
           ROUND(100 * RATIO_TO_REPORT(saldo_captado) OVER (PARTITION BY id_familia), 2) AS pct_familia
      FROM captacion c
)
SELECT familia, producto, cuentas, 
       ROUND(saldo_captado) AS saldo_captado, 
       puesto, 
       pct_familia
  FROM calculo_porcentaje
 WHERE puesto <= 3
 ORDER BY familia, puesto;