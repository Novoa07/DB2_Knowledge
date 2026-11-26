SET SERVEROUTPUT ON SIZE UNLIMITED

--==============================================================================
-- PARTE 3 — CURSORES                                         (10 puntos / 90 min)
--==============================================================================

------------------------------------------------------------------- 3.1 (2 pts)
-- Bloque anonimo que recorra, con un CURSOR EXPLICITO, los productos cuyo stock
-- consolidado este por debajo del stock minimo, e imprima un reporte con codigo,
-- nombre, stock actual, stock minimo y unidades faltantes, mas el total de
-- productos en esa condicion.
-- Debe usar OPEN, FETCH y CLOSE de forma explicita. El ciclo FOR implicito no se
-- acepta en este punto.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Se utiliza un cursor explicito para consultar los productos cuyo stock
-- consolidado es inferior al stock minimo. El cursor se controla manualmente
-- mediante OPEN, FETCH y CLOSE, permitiendo recorrer cada registro e imprimir
-- el codigo, nombre, stock actual, stock minimo y las unidades faltantes.
-- Adicionalmente, se utiliza una variable numerica para contar la cantidad total
-- de productos que se encuentran por debajo del stock minimo.

DECLARE

    CURSOR cur_productos_bajo_minimo IS
        SELECT codigo,
               producto,
               stock_total,
               stock_minimo,
               stock_minimo - stock_total AS unidades_faltantes
        FROM V_STOCK_CONSOLIDADO
        WHERE stock_total < stock_minimo
        ORDER BY codigo;


    r_producto cur_productos_bajo_minimo%ROWTYPE;

    vn_total_productos NUMBER := 0;

BEGIN

    DBMS_OUTPUT.PUT_LINE('==============================================');
    DBMS_OUTPUT.PUT_LINE(' PRODUCTOS POR DEBAJO DEL STOCK MINIMO');
    DBMS_OUTPUT.PUT_LINE('==============================================');


    OPEN cur_productos_bajo_minimo;


    LOOP

        FETCH cur_productos_bajo_minimo
        INTO r_producto;


        EXIT WHEN cur_productos_bajo_minimo%NOTFOUND;


        vn_total_productos := vn_total_productos + 1;


        DBMS_OUTPUT.PUT_LINE(
            'Codigo: ' || r_producto.codigo ||
            ' | Producto: ' || r_producto.producto ||
            ' | Stock actual: ' || r_producto.stock_total ||
            ' | Stock minimo: ' || r_producto.stock_minimo ||
            ' | Faltantes: ' || r_producto.unidades_faltantes
        );

    END LOOP;


    CLOSE cur_productos_bajo_minimo;


    DBMS_OUTPUT.PUT_LINE('----------------------------------------------');
    DBMS_OUTPUT.PUT_LINE(
        'Total de productos bajo minimo: ' || vn_total_productos
    );

END;
/
------------------------------------------------------------------- 3.2 (2 pts)
-- Bloque anonimo con un CURSOR PARAMETRIZADO que reciba identificador de cliente
-- y un rango de fechas, y muestre los pedidos CONFIRMADOS de ese cliente en ese
-- rango, con su total y la cantidad de lineas de cada pedido.
-- Pruebelo con el cliente 501 entre 2026-01-01 y 2026-12-31.
-- Los parametros deben declararse en el cursor, no tomarse del alcance del bloque.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Se utiliza un cursor parametrizado para permitir consultar los pedidos de
-- diferentes clientes y rangos de fechas sin modificar la consulta del cursor.
-- Los parametros se declaran directamente dentro del cursor, como exige el
-- enunciado. Se seleccionan solamente pedidos en estado CONFIRMADO y se utiliza
-- COUNT sobre DETALLE_PEDIDO para obtener la cantidad de lineas de cada pedido.

DECLARE

    CURSOR cur_pedidos_cliente (
        param_id_cliente   NUMBER,
        param_fecha_inicio DATE,
        param_fecha_fin    DATE
    ) IS
        SELECT p.id_pedido,
               p.fecha_pedido,
               p.total,
               COUNT(dp.linea) AS cantidad_lineas
        FROM PEDIDO p
        LEFT JOIN DETALLE_PEDIDO dp
               ON dp.id_pedido = p.id_pedido
        WHERE p.id_cliente = param_id_cliente
          AND p.estado = 'CONFIRMADO'
          AND p.fecha_pedido >= param_fecha_inicio
          AND p.fecha_pedido < param_fecha_fin + 1
        GROUP BY p.id_pedido,
                 p.fecha_pedido,
                 p.total
        ORDER BY p.fecha_pedido;


    r_pedido cur_pedidos_cliente%ROWTYPE;

    vb_encontro BOOLEAN := FALSE;

BEGIN

    DBMS_OUTPUT.PUT_LINE('==============================================');
    DBMS_OUTPUT.PUT_LINE(' PEDIDOS CONFIRMADOS DEL CLIENTE 501');
    DBMS_OUTPUT.PUT_LINE('==============================================');


    OPEN cur_pedidos_cliente(
        501,
        TO_DATE('2026-01-01', 'YYYY-MM-DD'),
        TO_DATE('2026-12-31', 'YYYY-MM-DD')
    );


    LOOP

        FETCH cur_pedidos_cliente
        INTO r_pedido;


        EXIT WHEN cur_pedidos_cliente%NOTFOUND;


        vb_encontro := TRUE;


        DBMS_OUTPUT.PUT_LINE(
            'Pedido: ' || r_pedido.id_pedido ||
            ' | Fecha: ' || TO_CHAR(r_pedido.fecha_pedido, 'YYYY-MM-DD') ||
            ' | Total: ' || r_pedido.total ||
            ' | Lineas: ' || r_pedido.cantidad_lineas
        );

    END LOOP;


    CLOSE cur_pedidos_cliente;


    IF NOT vb_encontro THEN

        DBMS_OUTPUT.PUT_LINE(
            'No se encontraron pedidos confirmados para el cliente.'
        );

    END IF;

END;
/

------------------------------------------------------------------- 3.3 (3 pts)
-- Bloque anonimo con un CURSOR FOR UPDATE que recorra los productos de una
-- categoria y ajuste su precio un porcentaje dado, usando WHERE CURRENT OF.
--   * No debe modificar productos inactivos
--   * El precio resultante no puede quedar por debajo del costo mas el margen
--     minimo de la categoria
-- Explique que bloqueo genera FOR UPDATE, cuanto dura, y por que WHERE CURRENT OF
-- es preferible a un UPDATE por clave primaria.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- Se utiliza un cursor FOR UPDATE para bloquear los productos activos de la
-- categoria seleccionada mientras se realiza la modificacion de sus precios.
-- El bloqueo evita que otra transaccion modifique simultaneamente esas filas y
-- permanece hasta que se realice COMMIT o ROLLBACK.
--
-- Para cada producto se calcula el nuevo precio aplicando el porcentaje indicado.
-- Adicionalmente, se calcula el precio minimo permitido utilizando el costo del
-- producto y el margen minimo definido para la categoria. Si el precio calculado
-- queda por debajo de este limite, se utiliza el precio minimo permitido.
--
-- WHERE CURRENT OF permite actualizar exactamente la fila sobre la cual se
-- encuentra posicionado el cursor, evitando realizar nuevamente una busqueda por
-- la llave primaria y manteniendo una relacion directa entre la fila leida y la
-- fila modificada.

DECLARE

    vn_id_categoria      NUMBER := 1;
    vn_porcentaje_ajuste NUMBER := 10;
    vn_margen_minimo     NUMBER;
    vn_precio_calculado  NUMBER;
    vn_precio_minimo     NUMBER;
    vn_precio_final      NUMBER;


    CURSOR cur_productos_categoria IS
        SELECT id_producto,
               codigo,
               precio_unitario,
               costo_unitario
        FROM PRODUCTO
        WHERE id_categoria = vn_id_categoria
          AND activo = 'S'
        FOR UPDATE OF precio_unitario;


    r_producto cur_productos_categoria%ROWTYPE;

BEGIN

    SELECT margen_minimo
    INTO vn_margen_minimo
    FROM CATEGORIA
    WHERE id_categoria = vn_id_categoria;


    OPEN cur_productos_categoria;


    LOOP

        FETCH cur_productos_categoria
        INTO r_producto;


        EXIT WHEN cur_productos_categoria%NOTFOUND;


        vn_precio_calculado :=
            r_producto.precio_unitario *
            (1 + vn_porcentaje_ajuste / 100);


        vn_precio_minimo :=
            r_producto.costo_unitario *
            (1 + vn_margen_minimo / 100);


        IF vn_precio_calculado < vn_precio_minimo THEN

            vn_precio_final := vn_precio_minimo;

        ELSE

            vn_precio_final := vn_precio_calculado;

        END IF;


        UPDATE PRODUCTO
        SET precio_unitario = ROUND(vn_precio_final, 2)
        WHERE CURRENT OF cur_productos_categoria;


        DBMS_OUTPUT.PUT_LINE(
            'Producto: ' || r_producto.codigo ||
            ' | Precio anterior: ' || r_producto.precio_unitario ||
            ' | Precio nuevo: ' || ROUND(vn_precio_final, 2)
        );


    END LOOP;


    CLOSE cur_productos_categoria;


    COMMIT;


EXCEPTION

    WHEN NO_DATA_FOUND THEN

        IF cur_productos_categoria%ISOPEN THEN
            CLOSE cur_productos_categoria;
        END IF;

        ROLLBACK;

        RAISE_APPLICATION_ERROR(
            -20020,
            'La categoria indicada no existe'
        );


    WHEN OTHERS THEN

        IF cur_productos_categoria%ISOPEN THEN
            CLOSE cur_productos_categoria;
        END IF;

        ROLLBACK;

        RAISE;

END;
/
------------------------------------------------------------------- 3.4 (2 pts)
-- SP_LISTAR_MOVIMIENTOS
-- Procedimiento que reciba un identificador de producto y devuelva un
-- SYS_REFCURSOR con los movimientos de inventario de ese producto, ordenados
-- por fecha. Incluya un bloque anonimo que consuma el cursor devuelto y lo cierre.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- El procedimiento utiliza un SYS_REFCURSOR para devolver al llamador un
-- conjunto de registros generado dinamicamente. El cursor contiene los
-- movimientos correspondientes al producto recibido como parametro y se ordena
-- cronologicamente por fecha de movimiento. El procedimiento solamente abre el
-- cursor; el bloque que lo recibe es responsable de recorrerlo mediante FETCH y
-- cerrarlo cuando termina de utilizarlo.

CREATE OR REPLACE PROCEDURE SP_LISTAR_MOVIMIENTOS (
    param_id_producto IN  NUMBER,
    param_cursor      OUT SYS_REFCURSOR
) IS

BEGIN

    OPEN param_cursor FOR

        SELECT id_movimiento,
               id_bodega,
               tipo,
               cantidad,
               fecha_mov,
               id_pedido,
               observacion
        FROM MOVIMIENTO_INVENTARIO
        WHERE id_producto = param_id_producto
        ORDER BY fecha_mov,
                 id_movimiento;

END SP_LISTAR_MOVIMIENTOS;
/

-- Bloque consumidor:

DECLARE

    cur_movimientos SYS_REFCURSOR;

    vn_id_movimiento NUMBER;
    vn_id_bodega     NUMBER;
    vv_tipo          VARCHAR2(10);
    vn_cantidad      NUMBER;
    vd_fecha_mov     DATE;
    vn_id_pedido     NUMBER;
    vv_observacion   VARCHAR2(200);

BEGIN


    SP_LISTAR_MOVIMIENTOS(
        param_id_producto => 1001,
        param_cursor      => cur_movimientos
    );


    DBMS_OUTPUT.PUT_LINE('==============================================');
    DBMS_OUTPUT.PUT_LINE(' MOVIMIENTOS DEL PRODUCTO 1001');
    DBMS_OUTPUT.PUT_LINE('==============================================');


    LOOP

        FETCH cur_movimientos
        INTO vn_id_movimiento,
             vn_id_bodega,
             vv_tipo,
             vn_cantidad,
             vd_fecha_mov,
             vn_id_pedido,
             vv_observacion;


        EXIT WHEN cur_movimientos%NOTFOUND;


        DBMS_OUTPUT.PUT_LINE(
            'Movimiento: ' || vn_id_movimiento ||
            ' | Bodega: ' || vn_id_bodega ||
            ' | Tipo: ' || vv_tipo ||
            ' | Cantidad: ' || vn_cantidad ||
            ' | Fecha: ' || TO_CHAR(vd_fecha_mov, 'YYYY-MM-DD') ||
            ' | Pedido: ' || NVL(TO_CHAR(vn_id_pedido), 'SIN PEDIDO') ||
            ' | Observacion: ' || NVL(vv_observacion, 'SIN OBSERVACION')
        );


    END LOOP;

    CLOSE cur_movimientos;


EXCEPTION

    WHEN OTHERS THEN

        IF cur_movimientos%ISOPEN THEN
            CLOSE cur_movimientos;
        END IF;

        RAISE;

END;
/

------------------------------------------------------------------- 3.5 (1 pt)
-- Bloque anonimo que cargue con BULK COLLECT los productos de una categoria en
-- una coleccion y use FORALL para actualizar su stock minimo.
-- Explique que costo concreto elimina esta tecnica y a partir de que volumen
-- empieza a notarse.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
-- BULK COLLECT permite recuperar varias filas de SQL hacia una coleccion PL/SQL
-- en una sola operacion, mientras que FORALL permite ejecutar una operacion DML
-- sobre todos los elementos de la coleccion sin realizar un UPDATE individual
-- desde PL/SQL para cada fila.
-- Esta tecnica reduce principalmente los cambios de contexto entre el motor
-- PL/SQL y el motor SQL, que ocurririan repetidamente en un procesamiento fila
-- por fila. No existe un numero universal a partir del cual sea obligatorio usar
-- procesamiento masivo, pero la diferencia comienza a ser medible con cientos
-- de registros y suele ser mucho mas evidente cuando se procesan miles de filas.

DECLARE


    TYPE t_ids_productos IS
        TABLE OF PRODUCTO.id_producto%TYPE;


    v_ids_productos t_ids_productos;


    vn_id_categoria      NUMBER := 1;
    vn_porcentaje_aumento NUMBER := 10;

BEGIN


    SELECT id_producto
    BULK COLLECT INTO v_ids_productos
    FROM PRODUCTO
    WHERE id_categoria = vn_id_categoria;


    IF v_ids_productos.COUNT > 0 THEN

        FORALL vn_indice IN 1 .. v_ids_productos.COUNT

            UPDATE PRODUCTO
            SET stock_minimo =
                CEIL(
                    stock_minimo *
                    (1 + vn_porcentaje_aumento / 100)
                )
            WHERE id_producto = v_ids_productos(vn_indice);


        DBMS_OUTPUT.PUT_LINE(
            'Productos actualizados: ' || SQL%ROWCOUNT
        );


        COMMIT;


    ELSE

        DBMS_OUTPUT.PUT_LINE(
            'No existen productos para la categoria indicada'
        );

    END IF;


EXCEPTION

    WHEN OTHERS THEN

        ROLLBACK;

        RAISE;

END;
/