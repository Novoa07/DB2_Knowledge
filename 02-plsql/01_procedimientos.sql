--==============================================================================
-- PARTE 1 — PROCEDIMIENTOS ALMACENADOS                        (8 puntos / 75 min)
--==============================================================================

------------------------------------------------------------------- 1.1 (2 pts)
-- SP_REGISTRAR_PRODUCTO
-- Registra un producto nuevo. Debe asignar el identificador desde SEQ_PRODUCTO,
-- validar que el precio de venta supere el costo unitario, verificar que la
-- categoria exista y manejar el caso de codigo duplicado. Devuelve el
-- identificador generado.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- El procedimiento valida que el precio de venta sea mayor que el costo unitario y que la categoría indicada exista antes de registrar
-- el producto. El identificador del nuevo producto se genera automáticamente mediante SEQ_PRODUCTO.NEXTVAL, garantizando un valor único
-- para la llave primaria y devolviéndolo por medio del parámetro OUT.
-- Además, se controla el caso de códigos duplicados mediante la excepción DUP_VAL_ON_INDEX, mostrando un mensaje de error personalizado.

CREATE OR REPLACE PROCEDURE SP_REGISTRAR_PRODUCTO (
    param_codigo        IN  VARCHAR2,
    param_nombre        IN  VARCHAR2,
    param_id_categoria  IN  NUMBER,
    param_precio        IN  NUMBER,
    param_costo         IN  NUMBER,
    param_stock_minimo  IN  NUMBER DEFAULT 0,
    param_id_producto   OUT NUMBER
) IS

    vn_categoria NUMBER;

    e_precio_invalido     EXCEPTION;
    e_categoria_no_existe EXCEPTION;

BEGIN

    IF param_precio <= param_costo THEN
        RAISE e_precio_invalido;
    END IF;


    SELECT COUNT(*)
    INTO vn_categoria
    FROM CATEGORIA
    WHERE id_categoria = param_id_categoria;


    IF vn_categoria = 0 THEN
        RAISE e_categoria_no_existe;
    END IF;


    param_id_producto := SEQ_PRODUCTO.NEXTVAL;


    INSERT INTO PRODUCTO (
        id_producto,
        codigo,
        nombre,
        id_categoria,
        precio_unitario,
        costo_unitario,
        stock_minimo,
        activo
    )
    VALUES (
        param_id_producto,
        param_codigo,
        param_nombre,
        param_id_categoria,
        param_precio,
        param_costo,
        param_stock_minimo,
        'S'
    );


EXCEPTION

    WHEN e_precio_invalido THEN
        RAISE_APPLICATION_ERROR(
            -20001,
            'El precio de venta debe ser mayor que el costo unitario'
        );


    WHEN e_categoria_no_existe THEN
        RAISE_APPLICATION_ERROR(
            -20002,
            'La categoria indicada no existe'
        );


    WHEN DUP_VAL_ON_INDEX THEN
        RAISE_APPLICATION_ERROR(
            -20003,
            'Ya existe un producto con el codigo ' || param_codigo
        );


END SP_REGISTRAR_PRODUCTO;
/

--
-- PRUEBAS
--

SHOW ERRORS PROCEDURE SP_REGISTRAR_PRODUCTO;

SET SERVEROUTPUT ON;


DECLARE
    vn_id NUMBER;
BEGIN

    SP_REGISTRAR_PRODUCTO(
        param_codigo       => 'TEST-001',
        param_nombre       => 'Producto de prueba',
        param_id_categoria => 1,
        param_precio       => 50000,
        param_costo        => 30000,
        param_stock_minimo => 10,
        param_id_producto  => vn_id
    );

    DBMS_OUTPUT.PUT_LINE('Producto creado con ID: ' || vn_id);

END;
/


SELECT id_producto,
       codigo,
       nombre
FROM PRODUCTO
WHERE codigo = 'TEST-001';

SELECT MAX(id_producto) AS max_id
FROM PRODUCTO;

SELECT SEQ_PRODUCTO.NEXTVAL AS siguiente_id
FROM DUAL;

SELECT id_producto,
       codigo,
       nombre
FROM PRODUCTO
WHERE id_producto = 1012;

ALTER SEQUENCE SEQ_PRODUCTO INCREMENT BY 3;

SELECT SEQ_PRODUCTO.NEXTVAL
FROM DUAL;

ALTER SEQUENCE SEQ_PRODUCTO INCREMENT BY 1;

SELECT MAX(id_producto) AS max_id
FROM PRODUCTO;

SELECT SEQ_PRODUCTO.NEXTVAL AS siguiente_id
FROM DUAL;

DECLARE
    vn_id NUMBER;
BEGIN

    SP_REGISTRAR_PRODUCTO(
        param_codigo       => 'TEST-002',
        param_nombre       => 'Producto precio invalido',
        param_id_categoria => 1,
        param_precio       => 20000,
        param_costo        => 30000,
        param_stock_minimo => 5,
        param_id_producto  => vn_id
    );

END;
/


DECLARE
    vn_id NUMBER;
BEGIN

    SP_REGISTRAR_PRODUCTO(
        param_codigo       => 'TEST-003',
        param_nombre       => 'Producto categoria invalida',
        param_id_categoria => 99,
        param_precio       => 50000,
        param_costo        => 30000,
        param_stock_minimo => 5,
        param_id_producto  => vn_id
    );

END;
/



------------------------------------------------------------------- 1.2 (3 pts)
-- SP_AJUSTAR_STOCK
-- Registra una ENTRADA, SALIDA o AJUSTE de inventario sobre una bodega.
-- Debe actualizar EXISTENCIA e insertar el registro en MOVIMIENTO_INVENTARIO,
-- devolviendo el saldo resultante.
--   * Si la combinacion bodega-producto no existe y el tipo es ENTRADA, crearla
--   * Si el tipo es SALIDA y no existe la combinacion, rechazar la operacion
--   * Una SALIDA nunca puede dejar la existencia en negativo
-- Proteja la lectura de la existencia frente a modificaciones concurrentes.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- El procedimiento valida que el tipo de movimiento sea ENTRADA, SALIDA o AJUSTE y que la cantidad sea mayor que cero.
-- La existencia del producto en la bodega se consulta mediante SELECT y FOR UPDATE para bloquear el registro mientras
-- se realiza la operación y evitar inconsistencias por accesos concurrentes. En una ENTRADA se incrementa el stock y, si la
-- combinación producto-bodega no existe, se crea. En una SALIDA se verifica que exista inventario suficiente para evitar saldos
-- negativos. En un AJUSTE se actualiza la existencia al valor indicado. Finalmente, se registra el movimiento en MOVIMIENTO_INVENTARIO
-- usando SEQ_MOVIMIENTO.NEXTVAL y se devuelve el saldo resultante mediante el parámetro OUT.

CREATE OR REPLACE PROCEDURE SP_AJUSTAR_STOCK (
    param_id_producto  IN  NUMBER,
    param_id_bodega    IN  NUMBER,
    param_tipo         IN  VARCHAR2,
    param_cantidad     IN  NUMBER,
    param_observacion  IN  VARCHAR2 DEFAULT NULL,
    param_saldo_final  OUT NUMBER
) IS

    vn_existencia NUMBER;

    e_tipo_invalido        EXCEPTION;
    e_cantidad_invalida    EXCEPTION;
    e_existencia_no_existe EXCEPTION;
    e_stock_insuficiente   EXCEPTION;

BEGIN

    IF UPPER(param_tipo) NOT IN ('ENTRADA', 'SALIDA', 'AJUSTE') THEN
        RAISE e_tipo_invalido;
    END IF;


    IF param_cantidad <= 0 THEN
        RAISE e_cantidad_invalida;
    END IF;


    BEGIN

        SELECT cantidad
        INTO vn_existencia
        FROM EXISTENCIA
        WHERE id_producto = param_id_producto
          AND id_bodega = param_id_bodega
        FOR UPDATE;


    EXCEPTION

        WHEN NO_DATA_FOUND THEN

            IF UPPER(param_tipo) = 'ENTRADA' THEN

                INSERT INTO EXISTENCIA (
                    id_bodega,
                    id_producto,
                    cantidad
                )
                VALUES (
                    param_id_bodega,
                    param_id_producto,
                    param_cantidad
                );

                param_saldo_final := param_cantidad;

            ELSE

                -- SALIDA o AJUSTE sobre una existencia inexistente
                RAISE e_existencia_no_existe;

            END IF;

    END;


    IF vn_existencia IS NOT NULL
       AND UPPER(param_tipo) = 'ENTRADA' THEN

        param_saldo_final := vn_existencia + param_cantidad;

        UPDATE EXISTENCIA
        SET cantidad = param_saldo_final
        WHERE id_producto = param_id_producto
          AND id_bodega = param_id_bodega;


    ELSIF vn_existencia IS NOT NULL
       AND UPPER(param_tipo) = 'SALIDA' THEN

        IF param_cantidad > vn_existencia THEN
            RAISE e_stock_insuficiente;
        END IF;

        param_saldo_final := vn_existencia - param_cantidad;

        UPDATE EXISTENCIA
        SET cantidad = param_saldo_final
        WHERE id_producto = param_id_producto
          AND id_bodega = param_id_bodega;


    ELSIF vn_existencia IS NOT NULL
       AND UPPER(param_tipo) = 'AJUSTE' THEN

        param_saldo_final := param_cantidad;

        UPDATE EXISTENCIA
        SET cantidad = param_saldo_final
        WHERE id_producto = param_id_producto
          AND id_bodega = param_id_bodega;

    END IF;


    INSERT INTO MOVIMIENTO_INVENTARIO (
        id_movimiento,
        id_producto,
        id_bodega,
        tipo,
        cantidad,
        fecha_mov,
        usuario_bd,
        observacion
    )
    VALUES (
        SEQ_MOVIMIENTO.NEXTVAL,
        param_id_producto,
        param_id_bodega,
        UPPER(param_tipo),
        param_cantidad,
        SYSDATE,
        USER,
        param_observacion
    );


EXCEPTION

    WHEN e_tipo_invalido THEN
        RAISE_APPLICATION_ERROR(
            -20004,
            'El tipo de movimiento debe ser ENTRADA, SALIDA o AJUSTE'
        );


    WHEN e_cantidad_invalida THEN
        RAISE_APPLICATION_ERROR(
            -20005,
            'La cantidad debe ser mayor que cero'
        );


    WHEN e_existencia_no_existe THEN
        RAISE_APPLICATION_ERROR(
            -20006,
            'No existe inventario para el producto en la bodega indicada'
        );


    WHEN e_stock_insuficiente THEN
        RAISE_APPLICATION_ERROR(
            -20007,
            'La salida supera la existencia disponible'
        );


END SP_AJUSTAR_STOCK;
/


---------------------------------------
-- PRUEBAS
---------------------------------------

SELECT object_name, object_type, status
FROM user_objects
WHERE object_name = 'SP_AJUSTAR_STOCK';


SELECT *
FROM EXISTENCIA
WHERE id_producto = 1001
  AND id_bodega = 1;


SET SERVEROUTPUT ON;


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1001,
        param_id_bodega   => 1,
        param_tipo        => 'ENTRADA',
        param_cantidad    => 10,
        param_observacion => 'Prueba entrada',
        param_saldo_final => vn_saldo
    );

    DBMS_OUTPUT.PUT_LINE('Saldo final: ' || vn_saldo);

END;
/


SELECT *
FROM MOVIMIENTO_INVENTARIO
WHERE id_producto = 1001
  AND id_bodega = 1
ORDER BY id_movimiento DESC;


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1001,
        param_id_bodega   => 1,
        param_tipo        => 'SALIDA',
        param_cantidad    => 5,
        param_observacion => 'Prueba salida',
        param_saldo_final => vn_saldo
    );

    DBMS_OUTPUT.PUT_LINE('Saldo final: ' || vn_saldo);

END;
/


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1001,
        param_id_bodega   => 1,
        param_tipo        => 'SALIDA',
        param_cantidad    => 999999,
        param_observacion => 'Prueba stock insuficiente',
        param_saldo_final => vn_saldo
    );

END;
/


SELECT *
FROM EXISTENCIA
WHERE id_producto = 1014
  AND id_bodega = 2;


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1014,
        param_id_bodega   => 2,
        param_tipo        => 'ENTRADA',
        param_cantidad    => 25,
        param_observacion => 'Nueva existencia',
        param_saldo_final => vn_saldo
    );

    DBMS_OUTPUT.PUT_LINE('Saldo final: ' || vn_saldo);

END;
/


SELECT *
FROM EXISTENCIA
WHERE id_producto = 1015
  AND id_bodega = 4;


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1015,
        param_id_bodega   => 4,
        param_tipo        => 'SALIDA',
        param_cantidad    => 5,
        param_observacion => 'Prueba inexistente',
        param_saldo_final => vn_saldo
    );

END;
/


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1001,
        param_id_bodega   => 1,
        param_tipo        => 'VENTA',
        param_cantidad    => 5,
        param_observacion => 'Tipo invalido',
        param_saldo_final => vn_saldo
    );

END;
/


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1001,
        param_id_bodega   => 1,
        param_tipo        => 'ENTRADA',
        param_cantidad    => 0,
        param_observacion => 'Cantidad invalida',
        param_saldo_final => vn_saldo
    );

END;
/


DECLARE
    vn_saldo NUMBER;
BEGIN

    SP_AJUSTAR_STOCK(
        param_id_producto => 1001,
        param_id_bodega   => 1,
        param_tipo        => 'AJUSTE',
        param_cantidad    => 50,
        param_observacion => 'Conteo fisico',
        param_saldo_final => vn_saldo
    );

    DBMS_OUTPUT.PUT_LINE('Saldo final: ' || vn_saldo);

END;
/



------------------------------------------------------------------- 1.3 (3 pts)
-- SP_CREAR_PEDIDO
-- Crea la cabecera de un pedido en estado BORRADOR y devuelve el identificador
-- generado. Debe rechazar clientes inactivos y clientes sin cupo de credito
-- disponible, con mensajes distinguibles entre si.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- El procedimiento valida que el cliente exista, se encuentre activo y tenga cupo de crédito disponible antes de crear el pedido.
-- Para determinar el cupo disponible se calcula la diferencia entre cupo_credito y saldo_pendiente. Se utilizan excepciones
-- independientes para distinguir los casos de cliente inexistente, cliente inactivo y cliente sin cupo disponible. Si todas
-- las validaciones se cumplen, se genera el identificador del pedido mediante SEQ_PEDIDO.NEXTVAL, se crea la cabecera en estado
-- BORRADOR con total inicial de 0 y se devuelve el identificador generado mediante el parámetro OUT.

CREATE OR REPLACE PROCEDURE SP_CREAR_PEDIDO (
    param_id_cliente  IN  NUMBER,
    param_id_pedido   OUT NUMBER
) IS

    vc_activo           CLIENTE.activo%TYPE;
    vn_cupo_credito     CLIENTE.cupo_credito%TYPE;
    vn_saldo_pendiente  CLIENTE.saldo_pendiente%TYPE;
    vn_cupo_disponible  NUMBER;

    e_cliente_no_existe EXCEPTION;
    e_cliente_inactivo  EXCEPTION;
    e_sin_cupo          EXCEPTION;

BEGIN

    BEGIN

        SELECT activo,
               cupo_credito,
               saldo_pendiente
        INTO   vc_activo,
               vn_cupo_credito,
               vn_saldo_pendiente
        FROM CLIENTE
        WHERE id_cliente = param_id_cliente;


    EXCEPTION

        WHEN NO_DATA_FOUND THEN
            RAISE e_cliente_no_existe;

    END;


    IF vc_activo = 'N' THEN
        RAISE e_cliente_inactivo;
    END IF;


    vn_cupo_disponible := vn_cupo_credito - vn_saldo_pendiente;


    IF vn_cupo_disponible <= 0 THEN
        RAISE e_sin_cupo;
    END IF;


    param_id_pedido := SEQ_PEDIDO.NEXTVAL;


    INSERT INTO PEDIDO (
        id_pedido,
        id_cliente,
        fecha_pedido,
        estado,
        total
    )
    VALUES (
        param_id_pedido,
        param_id_cliente,
        SYSDATE,
        'BORRADOR',
        0
    );


EXCEPTION

    WHEN e_cliente_no_existe THEN
        RAISE_APPLICATION_ERROR(
            -20008,
            'El cliente indicado no existe'
        );


    WHEN e_cliente_inactivo THEN
        RAISE_APPLICATION_ERROR(
            -20009,
            'El cliente se encuentra inactivo'
        );


    WHEN e_sin_cupo THEN
        RAISE_APPLICATION_ERROR(
            -20010,
            'El cliente no tiene cupo de credito disponible'
        );


END SP_CREAR_PEDIDO;
/


---------------------------------
-- PRUEBA
----------------------------------

DECLARE
    vn_id_pedido NUMBER;
BEGIN

    SP_CREAR_PEDIDO(
        param_id_cliente => 501,
        param_id_pedido  => vn_id_pedido
    );

    DBMS_OUTPUT.PUT_LINE('Pedido creado con ID: ' || vn_id_pedido);

END;
/


SELECT *
FROM PEDIDO
WHERE id_cliente = 501
ORDER BY id_pedido DESC;


DECLARE
    vn_id_pedido NUMBER;
BEGIN

    SP_CREAR_PEDIDO(
        param_id_cliente => 506,
        param_id_pedido  => vn_id_pedido
    );

END;
/


DECLARE
    vn_id_pedido NUMBER;
BEGIN

    SP_CREAR_PEDIDO(
        param_id_cliente => 505,
        param_id_pedido  => vn_id_pedido
    );

END;
/


DECLARE
    vn_id_pedido NUMBER;
BEGIN

    SP_CREAR_PEDIDO(
        param_id_cliente => 9999,
        param_id_pedido  => vn_id_pedido
    );

END;
/