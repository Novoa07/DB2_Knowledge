SET SERVEROUTPUT ON SIZE UNLIMITED

--==============================================================================
-- PARTE 4 — MANEJO DE EXCEPCIONES                             (9 puntos / 75 min)
--==============================================================================

------------------------------------------------------------------- 4.1 (2 pts)
-- FN_PRECIO_PRODUCTO
-- Funcion que reciba el CODIGO de un producto y retorne su precio, manejando
-- explicitamente NO_DATA_FOUND y TOO_MANY_ROWS, con retorno de -1 y -2
-- respectivamente, e imprimiendo un mensaje descriptivo en cada caso.
-- Explique en que situacion real se produciria TOO_MANY_ROWS sobre esta tabla,
-- considerando las restricciones que hoy tiene.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Considerando la estructura actual del esquema (script 01), la tabla PRODUCTO 
-- tiene una restriccion UNIQUE sobre la columna 'codigo' (uk_producto_codigo). 
-- Por lo tanto, bajo condiciones normales, la excepcion TOO_MANY_ROWS jamas 
-- se dispararia. La unica situacion real en la que este error ocurriria es 
-- si un administrador de base de datos (DBA) deshabilita o elimina la 
-- restriccion UNIQUE temporalmente y se insertan registros duplicados, o si el 
-- motor sufre una corrupcion de indices que devuelva mas de un ROWID para un 
-- solo codigo en el bloque de ejecucion.
CREATE OR REPLACE FUNCTION FN_PRECIO_PRODUCTO (
    param_codigo IN VARCHAR2
) RETURN NUMBER IS
    vn_precio NUMBER;
BEGIN
    SELECT precio_unitario
    INTO vn_precio
    FROM PRODUCTO
    WHERE codigo = param_codigo;

    RETURN vn_precio;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        DBMS_OUTPUT.PUT_LINE('Error: El producto con codigo ' || param_codigo || ' no fue encontrado.');
        RETURN -1;
    WHEN TOO_MANY_ROWS THEN
        DBMS_OUTPUT.PUT_LINE('Error: Se encontraron multiples registros para el codigo ' || param_codigo || '.');
        RETURN -2;
END FN_PRECIO_PRODUCTO;
/

------------------------------------------------------------------- 4.2 (2 pts)
-- SP_VALIDAR_DESPACHO
-- Procedimiento que verifique si puede despacharse una cantidad de un producto
-- desde una bodega. Debe declarar una EXCEPCION PROPIA, levantarla con RAISE
-- cuando la cantidad solicitada supere el disponible, y capturarla en el bloque
-- EXCEPTION.
-- Argumente por que conviene nombrar esa condicion en lugar de resolverla con un
-- condicional.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Nombrar la condicion como una excepcion propia (e_stock_insuficiente) permite 
-- separar la logica del "camino feliz" (happy path) del manejo de errores de 
-- negocio. Si usaramos un simple IF/ELSE, el codigo se anidaria volviendose 
-- dificil de mantener. Al usar RAISE, centralizamos la gestion del error en el 
-- bloque EXCEPTION, facilitando el registro (logging) y permitiendo que, si 
-- este procedimiento es llamado por otro paquete, el error pueda propagarse de  
-- forma estructurada hacia la capa superior de la aplicacion.
CREATE OR REPLACE PROCEDURE SP_VALIDAR_DESPACHO (
    param_id_producto IN NUMBER,
    param_id_bodega   IN NUMBER,
    param_cantidad    IN NUMBER
) IS
    vn_disponible NUMBER;
    e_stock_insuficiente EXCEPTION;
BEGIN
    
    SELECT NVL(SUM(cantidad), 0)
    INTO vn_disponible
    FROM EXISTENCIA
    WHERE id_producto = param_id_producto
      AND id_bodega = param_id_bodega;

    IF param_cantidad > vn_disponible THEN
        RAISE e_stock_insuficiente;
    END IF;

    DBMS_OUTPUT.PUT_LINE('Validacion exitosa: Hay stock suficiente para el despacho.');
EXCEPTION
    WHEN e_stock_insuficiente THEN
        DBMS_OUTPUT.PUT_LINE('Error de Negocio: La cantidad requerida (' || param_cantidad || 
                             ') supera el inventario disponible (' || vn_disponible || ').');
END SP_VALIDAR_DESPACHO;
/

------------------------------------------------------------------- 4.3 (2 pts)
-- SP_ANULAR_PEDIDO
-- Procedimiento que anule un pedido, usando RAISE_APPLICATION_ERROR con estos
-- codigos:
--     -20010  el pedido no existe
--     -20011  el pedido ya esta anulado
--     -20012  el pedido tiene mas de 30 dias
-- Explique la diferencia entre RAISE y RAISE_APPLICATION_ERROR, y en que caso el
-- cliente de la base de datos puede distinguirlos.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- La diferencia principal es el alcance y la comunicacion con el exterior. RAISE 
-- levanta una excepcion interna que, si no se maneja en un bloque EXCEPTION de 
-- PL/SQL, lanzara un error generico. Por otro lado, RAISE_APPLICATION_ERROR 
-- permite asignar un codigo personalizado (rango -20000 a -20999) y un mensaje 
-- que viajan directamente hasta el cliente de la base de datos (por ejemplo, 
-- una API en Java o C#). El cliente exterior puede atrapar ese codigo numerico 
-- exacto e informar al usuario final (ej: "Pedido vencido") en lugar de mostrar 
-- un mensaje nativo incomprensible de Oracle.
CREATE OR REPLACE PROCEDURE SP_ANULAR_PEDIDO (
    param_id_pedido IN NUMBER
) IS
    vv_estado       PEDIDO.estado%TYPE;
    vd_fecha_pedido PEDIDO.fecha_pedido%TYPE;
BEGIN
    SELECT estado, fecha_pedido
    INTO vv_estado, vd_fecha_pedido
    FROM PEDIDO
    WHERE id_pedido = param_id_pedido;

    IF vv_estado = 'ANULADO' THEN
        RAISE_APPLICATION_ERROR(-20011, 'El pedido ya esta anulado.');
    ELSIF (SYSDATE - vd_fecha_pedido) > 30 THEN
        RAISE_APPLICATION_ERROR(-20012, 'El pedido tiene mas de 30 dias y no puede anularse.');
    END IF;

    UPDATE PEDIDO
    SET estado = 'ANULADO'
    WHERE id_pedido = param_id_pedido;

    DBMS_OUTPUT.PUT_LINE('El pedido ' || param_id_pedido || ' ha sido anulado.');

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RAISE_APPLICATION_ERROR(-20010, 'El pedido especificado no existe.');
END SP_ANULAR_PEDIDO;
/

------------------------------------------------------------------- 4.4 (2 pts)
-- Bloque anonimo que intente insertar un producto con una categoria inexistente
-- y capture el error de integridad referencial asociando ORA-02291 a una
-- excepcion con nombre.
-- Explique que aporta esa asociacion frente a atrapar el error en un manejador
-- generico.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Atrapando el error con PRAGMA EXCEPTION_INIT vinculamos el codigo interno de 
-- Oracle (ORA-02291: violation of foreign key) a un nombre semantico claro 
-- (e_integridad_referencial). Si usaramos un manejador generico (WHEN OTHERS), 
-- estariamos atrapando TODOS los errores ciegamente, ocultando posibles fallas 
-- criticas de base de datos (como falta de espacio, red caida o tabla corrupta), 
-- convirtiendo la depuracion en una pesadilla al enmascarar la verdadera causa 
-- del fallo. La excepcion nombrada asegura que reaccionemos SOLO a ese error.
DECLARE
    e_integridad_referencial EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_integridad_referencial, -2291);
BEGIN
    
    INSERT INTO PRODUCTO (id_producto, codigo, nombre, id_categoria, precio_unitario, costo_unitario)
    VALUES (SEQ_PRODUCTO.NEXTVAL, 'ERR-01', 'Prueba Error FK', 999, 1000, 500);
    
    DBMS_OUTPUT.PUT_LINE('Exito inesperado: El registro fue insertado.');
EXCEPTION
    WHEN e_integridad_referencial THEN
        DBMS_OUTPUT.PUT_LINE('Fallo controlado: No se puede insertar el producto porque la categoria no existe (Violacion FK).');
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('Ocurrio un error no contemplado: ' || SQLERRM);
END;
/

------------------------------------------------------------------- 4.5 (1 pt)
-- SP_REGISTRAR_ERROR
-- Procedimiento que reciba el origen y registre en LOG_ERRORES el SQLCODE y el
-- SQLERRM actuales. El registro debe persistir aunque la transaccion principal
-- termine en ROLLBACK.
-- Explique por que se requiere esa independencia transaccional y describa un
-- escenario en el que esa misma independencia oculte informacion en lugar de
-- preservarla.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Se requiere PRAGMA AUTONOMOUS_TRANSACTION para aislar la transaccion del 
-- LOG de la transaccion de negocio principal. Si una venta falla, debemos hacer 
-- ROLLBACK de los inventarios y recibos, pero si no la aislaramos, el ROLLBACK 
-- tambien borraria la evidencia del log recien insertada. Un escenario donde 
-- esto oculte informacion es si el procedimiento autonomo modifica datos de 
-- negocio en vez de tablas de log; los cambios quedarian persistidos mientras 
-- el proceso padre falla, rompiendo la atomicidad (ACID) y dejando la base de 
-- datos en un estado de inconsistencia imperceptible.
CREATE OR REPLACE PROCEDURE SP_REGISTRAR_ERROR (
    param_origen  IN VARCHAR2,
    param_detalle IN VARCHAR2 DEFAULT NULL
) IS
    PRAGMA AUTONOMOUS_TRANSACTION;
    vn_codigo_error NUMBER        := SQLCODE;
    vv_mensaje      VARCHAR2(500) := SUBSTR(SQLERRM, 1, 500);
BEGIN
    INSERT INTO LOG_ERRORES (id_log, origen, codigo_error, mensaje, detalle)
    VALUES (SEQ_LOG.NEXTVAL, param_origen, vn_codigo_error, vv_mensaje, param_detalle);
    
    -- Este COMMIT solo afecta a LOG_ERRORES, no al proceso que llamo al SP.
    COMMIT; 
END SP_REGISTRAR_ERROR;
/