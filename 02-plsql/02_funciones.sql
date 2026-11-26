SET SERVEROUTPUT ON SIZE UNLIMITED

--==============================================================================
-- PARTE 2 — FUNCIONES                                         (8 puntos / 75 min)
--==============================================================================

------------------------------------------------------------------- 2.1 (2 pts)
-- FN_STOCK_DISPONIBLE
-- Retorna la cantidad disponible de un producto. Si se indica bodega, devuelve
-- el saldo de esa bodega; si p_id_bodega llega nulo, el consolidado de todas.
-- Un producto inexistente debe retornar cero y no una excepcion.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Se utiliza la funcion de grupo SUM() combinada con NVL(). Esto permite que 
-- la agregacion en una sola fila procese tanto el calculo del total como el 
-- manejo de nulos (producto sin stock o inexistente) sin necesidad de recurrir 
-- a un bloque EXCEPTION para NO_DATA_FOUND. Las funciones de grupo sin GROUP BY 
-- siempre devuelven una fila con valor NULL si no hay coincidencias, lo cual es 
-- transformado eficientemente a 0 por NVL, evitando excepciones costosas en 
-- tiempo de ejecucion.
CREATE OR REPLACE FUNCTION fn_stock_disponible (
    param_id_producto IN NUMBER,
    param_id_bodega   IN NUMBER DEFAULT NULL
) RETURN NUMBER IS
    vn_stock_total NUMBER;
BEGIN
    SELECT NVL(SUM(cantidad), 0)
    INTO vn_stock_total
    FROM EXISTENCIA
    WHERE id_producto = param_id_producto
      AND (id_bodega = param_id_bodega OR param_id_bodega IS NULL);

    RETURN vn_stock_total;
END fn_stock_disponible;
/

------------------------------------------------------------------- 2.2 (2 pts)
-- FN_CUPO_DISPONIBLE
-- Retorna el cupo de credito disponible del cliente, entendido como cupo menos
-- saldo pendiente. Un cliente inactivo retorna cero y el resultado nunca puede
-- ser negativo.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Se delega la logica de limites al motor SQL utilizando la funcion GREATEST() 
-- para asegurar nativamente que el valor minimo retornado sea 0 en caso de un 
-- saldo negativo, evitando multiples sentencias condicionales IF en PL/SQL. 
-- Asimismo, la validacion del cliente inactivo se maneja de forma elegante en 
-- el mismo nivel SQL con un CASE, reduciendo los cambios de contexto (Context 
-- Switches) entre el motor PL/SQL y el motor SQL, optimizando el rendimiento.
CREATE OR REPLACE FUNCTION fn_cupo_disponible (
    param_id_cliente IN NUMBER
) RETURN NUMBER IS
    vn_cupo_disponible NUMBER;
BEGIN
    SELECT CASE 
               WHEN activo = 'N' THEN 0
               ELSE GREATEST(cupo_credito - saldo_pendiente, 0)
           END
    INTO vn_cupo_disponible
    FROM CLIENTE
    WHERE id_cliente = param_id_cliente;

    RETURN vn_cupo_disponible;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RETURN 0;
END fn_cupo_disponible;
/

------------------------------------------------------------------- 2.3 (3 pts)
-- FN_CALCULAR_DESCUENTO
-- Retorna el VALOR en pesos del descuento aplicable, segun estas reglas
-- acumulables:
--     Monto mayor o igual a 2.000.000 ................. 8%
--     Monto entre 800.000 y 1.999.999 ................. 5%
--     Monto menor a 800.000 ........................... 0%
--     Adicional si el cliente no tiene saldo pendiente . 2%
--     Tope maximo acumulado ........................... 10%
-- La funcion retorna el valor del descuento, no el porcentaje.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- El diseno separa la obtencion del porcentaje base (mediante IF/ELSIF segun 
-- param_monto) de la bonificacion adicional. El tope maximo acumulado se impone 
-- sin condicionales extra utilizando la funcion LEAST(x, 10), garantizando que 
-- si la sumatoria de porcentajes da 11% o mas, se cape nativamente a 10. Por 
-- ultimo, la funcion retorna directamente la operacion matematica sobre param_monto,
-- cumpliendo estrictamente con devolver el valor nominal y no el porcentual.  
CREATE OR REPLACE FUNCTION fn_calcular_descuento (
    param_id_cliente IN NUMBER,
    param_monto      IN NUMBER
) RETURN NUMBER IS
    vn_porcentaje_base      NUMBER := 0;
    vn_porcentaje_adicional NUMBER := 0;
    vn_porcentaje_total     NUMBER := 0;
    vn_saldo_pendiente      CLIENTE.saldo_pendiente%TYPE;
BEGIN
    IF param_monto >= 2000000 THEN
        vn_porcentaje_base := 8;
    ELSIF param_monto >= 800000 THEN
        vn_porcentaje_base := 5;
    ELSE
        vn_porcentaje_base := 0;
    END IF;

    SELECT saldo_pendiente 
    INTO vn_saldo_pendiente
    FROM CLIENTE 
    WHERE id_cliente = param_id_cliente;

    IF vn_saldo_pendiente = 0 THEN
        vn_porcentaje_adicional := 2;
    END IF;

    vn_porcentaje_total := LEAST(vn_porcentaje_base + vn_porcentaje_adicional, 10);

    RETURN (param_monto * vn_porcentaje_total) / 100;

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RETURN 0; 
END fn_calcular_descuento;
/

------------------------------------------------------------------- 2.4 (1 pt)
-- Escriba una consulta que liste los clientes activos con su cupo disponible,
-- usando la funcion del punto 2.2, ordenados de mayor a menor.
-- Explique por que una funcion definida por el usuario puede invocarse desde
-- una sentencia SQL y que restriccion debe cumplir para poder hacerlo.
-------------------------------------------------------------------------------
-- RESPUESTA:
-- Para que una funcion PL/SQL (fn) pueda invocarse desde una consulta SQL, 
-- debe cumplir con el nivel de pureza WNDS (Write No Database State). Esto 
-- significa que la funcion no puede modificar datos de las tablas de la base 
-- de datos (no puede incluir sentencias INSERT, UPDATE, DELETE). Al ser solo 
-- de lectura o calculo, el motor SQL confia en ella para integrarla fila a fila.
--
SELECT id_cliente,
       documento,
       nombre,
       fn_cupo_disponible(id_cliente) AS cupo_disponible
FROM CLIENTE
WHERE activo = 'S'
ORDER BY cupo_disponible DESC;