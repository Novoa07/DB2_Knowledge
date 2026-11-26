SET SERVEROUTPUT ON SIZE UNLIMITED

--==============================================================================
-- PARTE 5 — DISPARADORES                                     (10 puntos / 90 min)
--==============================================================================
-- Los esqueletos de esta parte no incluyen la clausula de disparo. Definirla
-- hace parte del ejercicio.
--==============================================================================

------------------------------------------------------------------- 5.1 (2 pts)
-- TRG_CLIENTE_BI
-- Al insertar un cliente debe asignar el identificador desde SEQ_CLIENTE si
-- llega nulo, convertir el nombre a mayusculas sin espacios sobrantes y forzar
-- el estado activo a 'S' si no se indica.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- * BEFORE INSERT FOR EACH ROW: es el unico momento en que :NEW es modificable.
--   En un AFTER, asignar a :NEW produce ORA-04084; ademas, un AFTER llegaria
--   tarde: las restricciones NOT NULL de id_cliente y activo ya se habrian
--   evaluado y la fila habria sido rechazada antes de poder corregirla.
--   Debe ser de fila (FOR EACH ROW) porque trabaja sobre los valores de cada
--   fila; un disparador de sentencia no tiene acceso a :NEW.
-- * El identificador solo se toma de la secuencia cuando llega nulo, asi se
--   respetan los ids que el usuario o una migracion indiquen de forma explicita.
--   Los huecos en la secuencia (por ROLLBACK) son normales y no son un error.
-- * Nombre: UPPER(TRIM(...)) quita espacios al inicio y al final; REGEXP_REPLACE
--   colapsa los espacios repetidos internos a uno solo (interpretacion de
--   "espacios sobrantes"). Hacerlo en el disparador garantiza la regla sin
--   importar desde que aplicacion o herramienta se inserte.
-- * Estado activo: el DEFAULT 'S' de la columna solo se aplica cuando la
--   columna se omite del INSERT; si llega un NULL explicito, el DEFAULT no
--   actua. El IF del disparador cubre ese caso.
-- * Analisis operacional: SEQ_CLIENTE arranca en 500 y el script 01 NO la
--   sincronizo con los clientes cargados (501 a 507). Por eso el primer id
--   generado (500) funciona, pero el segundo (501) choca con la PK (ORA-00001).
--   Antes de usar el disparador hay que avanzar la secuencia (ver archivo de
--   pruebas). Solo actua en INSERT: un UPDATE posterior del nombre no se
--   normaliza, porque el enunciado solo lo pide al insertar.
-------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_CLIENTE_BI
BEFORE INSERT ON CLIENTE
FOR EACH ROW
BEGIN
    IF :NEW.id_cliente IS NULL THEN
        :NEW.id_cliente := SEQ_CLIENTE.NEXTVAL;
    END IF;

    :NEW.nombre := UPPER(TRIM(REGEXP_REPLACE(:NEW.nombre, '\s{2,}', ' ')));

    IF :NEW.activo IS NULL THEN
        :NEW.activo := 'S';
    END IF;
END TRG_CLIENTE_BI;
/

------------------------------------------------------------------- 5.2 (2 pts)
-- TRG_PRODUCTO_AU_PRECIO
-- Debe registrar en AUDITORIA_PRECIO todo cambio de precio, calculando la
-- variacion porcentual, y dispararse unicamente cuando el precio efectivamente
-- cambie, resolviendo esa condicion con la clausula WHEN y no dentro del cuerpo.
-- Explique la diferencia entre ambas formas.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- * AFTER UPDATE: la auditoria debe registrar solo cambios que ya fueron
--   aceptados por las validaciones (TRG_PRODUCTO_BIU_MARGEN y las restricciones
--   CHECK). Con un BEFORE se auditaria un precio que todavia puede ser
--   rechazado, y el resultado dependeria del orden entre disparadores.
-- * UPDATE OF precio_unitario: el disparador ni se evalua cuando la sentencia
--   no menciona esa columna (por ejemplo, un UPDATE de stock_minimo).
--   Pero UPDATE OF se activa aunque el valor quede igual ("SET precio = precio"),
--   por eso ademas se necesita el WHEN.
-- * Diferencia WHEN vs IF en el cuerpo:
--     - WHEN lo evalua el motor ANTES de invocar el bloque PL/SQL. Si es falso,
--       el cuerpo nunca se ejecuta: no hay cambio de contexto SQL -> PL/SQL ni
--       costo de ejecutar el disparador. Con IF en el cuerpo, el disparador se
--       ejecuta por cada fila afectada y recien adentro se descarta; en una
--       actualizacion masiva (p. ej. el cursor 3.3) la diferencia es medible.
--     - WHEN es declarativo: la condicion queda visible en el encabezado y en
--       USER_TRIGGERS.WHEN_CLAUSE, sin leer el cuerpo.
--     - Limites del WHEN: solo aplica a disparadores de fila, acepta una
--       expresion SQL (sin subconsultas) y en ella NEW/OLD se escriben sin ':'.
-- * Comparacion con <>: precio_unitario es NOT NULL, asi que <> no pierde
--   cambios por NULL. Si la columna admitiera NULL habria que usar LNNVL o NVL.
-- * variacion_pct = (nuevo - anterior) / anterior * 100, con 2 decimales. No hay
--   division por cero porque CK_PRODUCTO_PRECIO obliga a precio > 0.
-- * usuario_bd y fecha_cambio se llenan por DEFAULT de la tabla.
-------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_PRODUCTO_AU_PRECIO
AFTER UPDATE OF precio_unitario ON PRODUCTO
FOR EACH ROW
WHEN (NEW.precio_unitario <> OLD.precio_unitario)
BEGIN
    INSERT INTO AUDITORIA_PRECIO
        (id_auditoria, id_producto, precio_anterior, precio_nuevo, variacion_pct)
    VALUES
        (SEQ_AUDITORIA.NEXTVAL,
         :NEW.id_producto,
         :OLD.precio_unitario,
         :NEW.precio_unitario,
         ROUND((:NEW.precio_unitario - :OLD.precio_unitario)
               / :OLD.precio_unitario * 100, 2));
END TRG_PRODUCTO_AU_PRECIO;
/

------------------------------------------------------------------- 5.3 (2 pts)
-- TRG_PRODUCTO_BIU_MARGEN
-- Debe impedir que se guarde un producto cuyo precio no alcance el margen minimo
-- de su categoria, segun la formula precio >= costo * (1 + margen/100),
-- rechazando la operacion con el error -20020.
-- Considere que debe ocurrir cuando la categoria indicada no existe, y justifique
-- su decision.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- * BEFORE: es una validacion; debe rechazar antes de escribir la fila.
-- * INSERT OR UPDATE OF precio_unitario, costo_unitario, id_categoria: la regla
--   depende solo de esas tres columnas. Un UPDATE que toque otras (stock_minimo,
--   activo, nombre) no puede romperla, asi que no se paga la consulta a CATEGORIA.
-- * Se consulta CATEGORIA (otra tabla), no PRODUCTO, por lo que no hay error de
--   tabla mutante.
-- * La comparacion usa NUMBER, que es decimal exacto: el limite es inclusivo
--   (precio = costo * (1 + margen/100) se acepta) y no hay errores de redondeo
--   binario como los habria con FLOAT.
-- * DECISION cuando la categoria no existe: el disparador NO levanta error
--   propio y deja pasar la fila; quien la rechaza es la llave foranea
--   FK_PRODUCTO_CATEGORIA con ORA-02291. Razones: (1) la integridad referencial
--   ya es responsabilidad de la FK, y duplicarla en el disparador crearia dos
--   mensajes distintos para el mismo problema; (2) un -20020 aqui diria
--   "margen insuficiente", que seria un diagnostico falso; (3) el ejercicio 4.4
--   necesita precisamente que el INSERT con categoria inexistente llegue a la
--   FK para capturar ORA-02291 con PRAGMA EXCEPTION_INIT; si el disparador
--   lanzara su propio error, el 4.4 jamas veria el ORA-02291.
-- * Limite conocido: si luego cambia CATEGORIA.margen_minimo, los productos ya
--   guardados no se revalidan; la regla se aplica cuando el producto se toca.
-------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_PRODUCTO_BIU_MARGEN
BEFORE INSERT OR UPDATE OF precio_unitario, costo_unitario, id_categoria ON PRODUCTO
FOR EACH ROW
DECLARE
    vn_margen  CATEGORIA.margen_minimo%TYPE;
    vn_minimo  NUMBER;
BEGIN
    SELECT margen_minimo
      INTO vn_margen
      FROM CATEGORIA
     WHERE id_categoria = :NEW.id_categoria;

    vn_minimo := :NEW.costo_unitario * (1 + vn_margen / 100);

    IF :NEW.precio_unitario < vn_minimo THEN
        RAISE_APPLICATION_ERROR(-20020,
            'Precio ' || :NEW.precio_unitario || ' inferior al minimo permitido '
            || ROUND(vn_minimo, 2) || ' (costo ' || :NEW.costo_unitario
            || ' con margen minimo de ' || vn_margen || '% de la categoria '
            || :NEW.id_categoria || ')');
    END IF;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        NULL;  -- categoria inexistente: la rechaza la FK con ORA-02291
END TRG_PRODUCTO_BIU_MARGEN;
/

------------------------------------------------------------------- 5.4 (2 pts)
-- TRG_DETALLE_AI_STOCK
-- Al insertar una linea de pedido debe descontar el stock de la bodega indicada
-- y registrar el movimiento de SALIDA correspondiente. Si no hay stock suficiente
-- debe abortar la operacion con el error -20030.
-- Explique por que el momento de disparo que eligio es el correcto y que dejaria
-- de funcionar con el contrario.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- * AFTER INSERT FOR EACH ROW. Segun el orden de disparo de Oracle, por cada
--   fila: (1) BEFORE ROW, (2) se inserta la fila y se verifican PK, FK y CHECK,
--   (3) AFTER ROW. Con AFTER, el descuento de stock solo corre para una linea
--   que ya es valida y forma parte de la tabla. No se modifica :NEW, asi que no
--   se necesita un BEFORE.
-- * Que dejaria de funcionar con BEFORE: el disparador actuaria sobre una fila
--   que aun no paso las restricciones. Ejemplo: una linea con cantidad negativa
--   (que CK_DETALLE_CANTIDAD rechazaria despues) haria que el UPDATE SUMARA
--   stock antes de ser rechazada; una linea duplicada en la PK tambien
--   descontaria antes de fallar. Ademas, en BEFORE la linea no existe todavia en
--   DETALLE_PEDIDO, asi que cualquier consulta que la necesite no la veria.
--   (La atomicidad no es la diferencia: si la sentencia falla, Oracle deshace
--   tambien lo que hizo el disparador en ambos casos.)
-- * Verificar y descontar en UNA sola sentencia:
--     UPDATE ... SET cantidad = cantidad - :NEW.cantidad ... AND cantidad >= :NEW.cantidad
--   Un SELECT previo seguido de un UPDATE deja una ventana de concurrencia
--   (dos sesiones leen 10, ambas descuentan 8 y el saldo queda en -6). Con la
--   condicion dentro del UPDATE, la fila se bloquea y la segunda sesion espera
--   y reevalua la condicion con el saldo ya descontado. CK_EXISTENCIA_CANTIDAD
--   queda como ultima barrera.
-- * SQL%ROWCOUNT = 0 cubre dos causas: que la combinacion bodega-producto no
--   exista o que el saldo sea menor. Ambas se rechazan con -20030; el mensaje
--   informa el disponible para diferenciarlas.
-- * No se invoca SP_AJUSTAR_STOCK para no acoplar este disparador a la firma de
--   un objeto de otra parte y porque debe abortar con el codigo especifico -20030.
-- * Analisis operacional: solo actua en INSERT, como pide el enunciado. Un
--   UPDATE de cantidad o un DELETE de la linea NO devuelven ni descuentan stock;
--   en produccion se requeriria cubrir esos casos (o prohibirlos).
-------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_DETALLE_AI_STOCK
AFTER INSERT ON DETALLE_PEDIDO
FOR EACH ROW
DECLARE
    vn_disponible EXISTENCIA.cantidad%TYPE;
BEGIN
    UPDATE EXISTENCIA
       SET cantidad = cantidad - :NEW.cantidad
     WHERE id_bodega   = :NEW.id_bodega
       AND id_producto = :NEW.id_producto
       AND cantidad   >= :NEW.cantidad;

    IF SQL%ROWCOUNT = 0 THEN
        BEGIN
            SELECT cantidad
              INTO vn_disponible
              FROM EXISTENCIA
             WHERE id_bodega   = :NEW.id_bodega
               AND id_producto = :NEW.id_producto;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                vn_disponible := 0;
        END;

        RAISE_APPLICATION_ERROR(-20030,
            'Stock insuficiente: producto ' || :NEW.id_producto || ' en bodega '
            || :NEW.id_bodega || ' (solicitado ' || :NEW.cantidad
            || ', disponible ' || vn_disponible || ')');
    END IF;

    INSERT INTO MOVIMIENTO_INVENTARIO
        (id_movimiento, id_producto, id_bodega, tipo, cantidad, fecha_mov,
         id_pedido, observacion)
    VALUES
        (SEQ_MOVIMIENTO.NEXTVAL, :NEW.id_producto, :NEW.id_bodega, 'SALIDA',
         :NEW.cantidad, SYSDATE, :NEW.id_pedido,
         'Despacho de pedido ' || :NEW.id_pedido || ' linea ' || :NEW.linea);
END TRG_DETALLE_AI_STOCK;
/

------------------------------------------------------------------- 5.5 (1 pt)
-- TRG_DETALLE_TOTAL
-- Debe recalcular el total de la cabecera del pedido despues de cualquier
-- insercion, actualizacion o borrado de sus lineas.
-- Documente el error que obtiene en su primer intento, en que momento aparece,
-- y como lo resuelve la construccion que finalmente utilizo.
-- Este punto no se califica sin esa explicacion.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- PRIMER INTENTO (disparador de fila que suma las lineas del pedido):
--
--   CREATE OR REPLACE TRIGGER TRG_DETALLE_TOTAL_V1
--   AFTER INSERT OR UPDATE OR DELETE ON DETALLE_PEDIDO
--   FOR EACH ROW
--   BEGIN
--       UPDATE PEDIDO
--          SET total = (SELECT NVL(SUM(subtotal), 0) FROM DETALLE_PEDIDO
--                        WHERE id_pedido = NVL(:NEW.id_pedido, :OLD.id_pedido))
--        WHERE id_pedido = NVL(:NEW.id_pedido, :OLD.id_pedido);
--   END;
--
-- ERROR: ORA-04091: table <ESQUEMA>.DETALLE_PEDIDO is mutating, trigger/function
--        may not see it   (seguido de ORA-06512 y ORA-04088).
--   >>> GRUPO: reproduzcan este intento y peguen aqui la salida REAL. <<<
--   >>> Usen un UPDATE o DELETE de una linea, o un INSERT ... SELECT de varias
--   >>> filas; un INSERT ... VALUES de una sola fila no siempre lo dispara.
--
-- CUANDO APARECE: en TIEMPO DE EJECUCION, al disparar la primera fila de la
--   sentencia DML; NO al crear el disparador (CREATE TRIGGER compila sin error,
--   porque el compilador no puede saber que tabla estara en modificacion).
--
-- QUE ES LA TABLA MUTANTE: una tabla esta "mutando" mientras la sentencia que
--   disparo el trigger de fila la esta modificando. En ese instante algunas filas
--   ya cambiaron y otras no, y el resultado de un SELECT sobre ella dependeria
--   del orden en que Oracle procese las filas. Para evitar resultados
--   indeterminados, Oracle prohibe que un disparador de FILA lea o modifique la
--   tabla de su propia sentencia (ORA-04091). Aqui la causa es que el disparador
--   de fila consulta DETALLE_PEDIDO (SUM) mientras DETALLE_PEDIDO esta mutando.
--
-- COMO LO RESUELVE EL COMPOUND TRIGGER:
--   - AFTER EACH ROW: no consulta ninguna tabla; solo anota en una coleccion
--     (variable de la seccion declarativa, compartida por todas las secciones)
--     el id de cada pedido afectado. Sin acceso a DETALLE_PEDIDO, no hay ORA-04091.
--   - AFTER STATEMENT: corre UNA vez, cuando la sentencia ya termino de modificar
--     la tabla y esta ya no esta mutando; ahi si se puede hacer el SUM.
--   - La coleccion usa el id como indice, asi que un pedido con muchas lineas
--     afectadas se recalcula una sola vez, no una por fila.
--   - El estado de la coleccion vive solo durante la sentencia y Oracle lo libera
--     al terminar, por lo que no hay que limpiarlo entre sentencias. Con dos
--     disparadores separados y variables de paquete habria que hacerlo a mano.
--
-- DETALLES DE DISENO:
--   - En UPDATE se anotan :OLD.id_pedido y :NEW.id_pedido por si la linea cambia
--     de pedido (se recalculan ambas cabeceras); en DELETE solo existe :OLD.
--   - Antes de sumar se bloquea la cabecera con SELECT ... FOR UPDATE. Si dos
--     sesiones modifican lineas del mismo pedido, la segunda espera y su SUM se
--     ejecuta despues de que la primera confirmo, asi ve sus lineas y el total
--     no queda desactualizado por concurrencia.
--   - total = SUM(subtotal): el total de la cabecera es bruto (asi estan los
--     datos cargados). Si la Parte 6 guarda un total con descuento, cualquier
--     cambio posterior de lineas lo reemplaza por el bruto.
-------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_DETALLE_TOTAL
FOR INSERT OR UPDATE OR DELETE ON DETALLE_PEDIDO
COMPOUND TRIGGER

    -- Conjunto de pedidos afectados por la sentencia (indice = id del pedido)
    TYPE t_pedidos IS TABLE OF BOOLEAN INDEX BY VARCHAR2(12);
    vt_pedidos  t_pedidos;

    AFTER EACH ROW IS
    BEGIN
        IF INSERTING OR UPDATING THEN
            vt_pedidos(TO_CHAR(:NEW.id_pedido)) := TRUE;
        END IF;
        IF DELETING OR UPDATING THEN
            vt_pedidos(TO_CHAR(:OLD.id_pedido)) := TRUE;
        END IF;
    END AFTER EACH ROW;

    AFTER STATEMENT IS
        vv_clave  VARCHAR2(12);
        vn_id     PEDIDO.id_pedido%TYPE;
        vn_bloq   PEDIDO.id_pedido%TYPE;
    BEGIN
        vv_clave := vt_pedidos.FIRST;
        WHILE vv_clave IS NOT NULL LOOP
            vn_id := TO_NUMBER(vv_clave);
            BEGIN
                SELECT id_pedido INTO vn_bloq
                  FROM PEDIDO
                 WHERE id_pedido = vn_id
                   FOR UPDATE;

                UPDATE PEDIDO
                   SET total = (SELECT NVL(SUM(subtotal), 0)
                                  FROM DETALLE_PEDIDO
                                 WHERE id_pedido = vn_id)
                 WHERE id_pedido = vn_id;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    NULL;  -- la cabecera ya no existe: nada que recalcular
            END;
            vv_clave := vt_pedidos.NEXT(vv_clave);
        END LOOP;
    END AFTER STATEMENT;

END TRG_DETALLE_TOTAL;
/

------------------------------------------------------------------- 5.6 (1 pt)
-- TRG_V_STOCK_IO
-- Debe permitir actualizar el precio y el stock minimo del producto a traves de
-- la vista V_STOCK_CONSOLIDADO.
-- Explique por que esa vista no es actualizable de forma directa.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- * POR QUE NO ES ACTUALIZABLE: la vista contiene GROUP BY y la funcion de
--   agregacion SUM, ademas de un JOIN con un LEFT JOIN. Una fila de la vista
--   resume varias filas de EXISTENCIA (stock_total es un valor calculado, no
--   almacenado) y Oracle no puede traducir un UPDATE sobre ella a cambios
--   sobre filas concretas de las tablas base (no hay tabla "key-preserved").
--   Por eso el UPDATE directo falla con ORA-01732 (operacion DML no valida en
--   esta vista).
-- * INSTEAD OF: es el unico tipo de disparador para vistas; reemplaza la
--   operacion, y por definicion es de fila. Con el, la sentencia UPDATE sobre
--   la vista "se ejecuta" como el codigo del disparador, que la dirige a
--   PRODUCTO usando id_producto como clave.
-- * Solo se propagan precio_unitario y stock_minimo, que son columnas reales de
--   PRODUCTO. Si la sentencia intenta cambiar otra columna de la vista
--   (codigo, producto, categoria, stock_total, id_producto) se rechaza con
--   -20040; ignorarla en silencio haria que Oracle informara "1 fila
--   actualizada" sin haber cambiado nada, que es peor que un error.
-- * El UPDATE hacia PRODUCTO sigue pasando por los demas disparadores:
--   TRG_PRODUCTO_BIU_MARGEN valida el margen y TRG_PRODUCTO_AU_PRECIO audita el
--   cambio de precio. El disparador de la vista no duplica esas reglas.
-- * Analisis operacional: cada fila de la vista afectada genera un UPDATE sobre
--   PRODUCTO; una actualizacion masiva por la vista es por tanto fila a fila.
-------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_V_STOCK_IO
INSTEAD OF UPDATE ON V_STOCK_CONSOLIDADO
FOR EACH ROW
BEGIN
    IF :NEW.id_producto <> :OLD.id_producto
       OR :NEW.codigo    <> :OLD.codigo
       OR :NEW.producto  <> :OLD.producto
       OR :NEW.categoria <> :OLD.categoria
       OR :NEW.stock_total <> :OLD.stock_total THEN
        RAISE_APPLICATION_ERROR(-20040,
            'Solo se pueden modificar precio_unitario y stock_minimo a traves de V_STOCK_CONSOLIDADO');
    END IF;

    UPDATE PRODUCTO
       SET precio_unitario = :NEW.precio_unitario,
           stock_minimo    = :NEW.stock_minimo
     WHERE id_producto = :OLD.id_producto;
END TRG_V_STOCK_IO;
/
