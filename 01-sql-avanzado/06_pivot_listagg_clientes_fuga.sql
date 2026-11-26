-- #####################################################################
-- EJERCICIO 3.6 — PIVOT y LISTAGG
-- #####################################################################

-- MODELO (resuelto) — valor transferido por canal y trimestre, en columnas
SELECT *
  FROM (SELECT canal,
               'T' || TO_CHAR(fecha_transf,'Q') AS trimestre,
               valor
          FROM transferencia
         WHERE fecha_transf >= DATE '2026-01-01'
           AND fecha_transf <  DATE '2027-01-01'
           AND estado = 'APLICADA')
 PIVOT (ROUND(SUM(valor)) FOR trimestre IN ('T1' AS t1, 'T2' AS t2,
                                            'T3' AS t3, 'T4' AS t4))
 ORDER BY canal;

-- MODELO (resuelto) — los 10 clientes con más saldo y qué productos tienen
SELECT cl.id_cliente, cl.nombre, cl.segmento,
       ROUND(SUM(c.saldo)) AS saldo_total,
       COUNT(*)            AS cuentas,
       LISTAGG(DISTINCT p.nombre, ', ')
         WITHIN GROUP (ORDER BY p.nombre) AS productos
  FROM cliente cl
  JOIN cuenta  c ON c.id_cliente  = cl.id_cliente
  JOIN catalogo_producto p ON p.id_producto = c.id_producto
 WHERE c.estado = 'ACTIVA'
 GROUP BY cl.id_cliente, cl.nombre, cl.segmento
 ORDER BY saldo_total DESC
 FETCH FIRST 10 ROWS WITH TIES;

--  ESCRIBA 3.5 — Un informe de "clientes en fuga": clientes
--  PREFERENCIAL cuya última transferencia tiene más de 120 días,
--  mostrando cuántos días llevan inactivos, su saldo total y cuántos
--  productos tienen contratados.

WITH ultimas_trx AS (
    
    SELECT c.id_cliente,
           MAX(t.fecha_transf) AS ultima_fecha
      FROM cuenta c
      JOIN transferencia t ON t.cuenta_origen = c.id_cuenta
     GROUP BY c.id_cliente
)
SELECT cl.id_cliente,
       cl.nombre,
       TRUNC(SYSDATE) - TRUNC(u.ultima_fecha) AS dias_inactividad,
       ROUND(SUM(c.saldo)) AS saldo_total,
       COUNT(c.id_cuenta) AS productos_contratados
  FROM cliente cl
  JOIN cuenta c ON c.id_cliente = cl.id_cliente
  JOIN ultimas_trx u ON u.id_cliente = cl.id_cliente
 WHERE cl.segmento = 'PREFERENCIAL'
   AND (TRUNC(SYSDATE) - TRUNC(u.ultima_fecha)) > 120
 GROUP BY cl.id_cliente, cl.nombre, u.ultima_fecha
 ORDER BY dias_inactividad DESC;