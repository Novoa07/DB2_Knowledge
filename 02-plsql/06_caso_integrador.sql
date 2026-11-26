SET SERVEROUTPUT ON SIZE UNLIMITED

--==============================================================================
-- PARTE 6 — CASO INTEGRADOR                                   (5 puntos / 45 min)
--==============================================================================

-------------------------------------------------------------------------------
-- PKG_VENTAS
-- Construya un PAQUETE que exponga el procedimiento SP_FACTURAR_PEDIDO, el cual,
-- para un pedido en estado BORRADOR, debe:
--
--   1. Validar que el pedido exista y este en BORRADOR
--   2. Recorrer sus lineas con un cursor y acumular el subtotal
--   3. Calcular el descuento con FN_CALCULAR_DESCUENTO
--   4. Validar contra FN_CUPO_DISPONIBLE que el cliente tenga cupo suficiente
--   5. Actualizar el total del pedido y cambiar su estado a CONFIRMADO
--   6. Incrementar el saldo pendiente del cliente
--   7. Usar SAVEPOINT y revertir parcialmente ante cualquier fallo, registrando
--      el error con SP_REGISTRAR_ERROR
--   8. Devolver por parametros OUT el total facturado y el descuento aplicado
--
-- Firma esperada:
--   PKG_VENTAS.SP_FACTURAR_PEDIDO(p_id_pedido IN NUMBER,
--                                 p_total     OUT NUMBER,
--                                 p_descuento OUT NUMBER)
--
-- Se evalua la integracion. El procedimiento debe apoyarse en los objetos de las
-- partes 1 a 5 y no reimplementar su logica: uno que vuelva a codificar el
-- calculo del descuento pierde la mitad del puntaje de esta parte.
-- Defina explicitamente el alcance transaccional y justifique donde decidio
-- ubicar la confirmacion de la transaccion.
-------------------------------------------------------------------------------
-- JUSTIFICACION:
--
-- * ALCANCE TRANSACCIONAL. El paquete NO hace COMMIT. La transaccion la abre y
--   la cierra quien llama, por tres razones: (1) facturar suele ser un paso de
--   una operacion mayor (crear el pedido, agregar lineas, facturar) que el
--   llamador debe poder confirmar o descartar completa; un COMMIT interno
--   confirmaria tambien trabajo previo del llamador que aun no esta validado;
--   (2) lo unico que el paquete revierte por su cuenta es lo que hizo el mismo,
--   con ROLLBACK TO SAVEPOINT, que deja intacto lo anterior de la transaccion
--   del llamador; (3) el llamador conoce el contexto (un lote de pedidos, una
--   aplicacion) y decide el COMMIT despues de recibir los parametros OUT.
-- * SAVEPOINT + manejador unico. Todas las fallas salen como
--   RAISE_APPLICATION_ERROR (-20050 a -20053, fuera de los codigos usados en
--   las partes 1 a 5). Un solo WHEN OTHERS revierte al savepoint, registra el
--   error y relanza con RAISE (la misma excepcion, con su codigo original).
--   Se usa RAISE_APPLICATION_ERROR y no excepciones declaradas porque una
--   excepcion declarada sin EXCEPTION_INIT tiene SQLCODE = 1 y SQLERRM =
--   'User-Defined Exception': SP_REGISTRAR_ERROR (que registra SQLCODE y
--   SQLERRM actuales, como pide el punto 4.5) perderia la causa real.
-- * Registro del error. SP_REGISTRAR_ERROR es autonoma: se invoca despues del
--   ROLLBACK TO y su COMMIT confirma solo el registro, que sobrevive aunque el
--   llamador termine con ROLLBACK total.
-- * Integracion. No reimplementa reglas: el descuento sale de
--   FN_CALCULAR_DESCUENTO, el cupo de FN_CUPO_DISPONIBLE y el error de
--   SP_REGISTRAR_ERROR. El UPDATE de PEDIDO no toca DETALLE_PEDIDO, por lo que
--   TRG_DETALLE_TOTAL (que recalcula el total bruto al cambiar lineas) no se
--   dispara y el total neto queda guardado.
-- * Concurrencia. SELECT ... FOR UPDATE sobre el pedido impide que dos sesiones
--   lo facturen a la vez (doble cargo al saldo). Tambien se bloquea la fila del
--   cliente ANTES de calcular descuento y cupo: ambos dependen del saldo
--   pendiente, y sin ese bloqueo dos pedidos distintos del mismo cliente,
--   facturados al tiempo, pasarian la validacion de cupo con el mismo saldo y
--   podrian excederlo.
-- * Parametros OUT. Si ocurre un error, Oracle no devuelve los valores OUT al
--   llamador (la excepcion los descarta).

CREATE OR REPLACE PACKAGE PKG_VENTAS IS

    PROCEDURE SP_FACTURAR_PEDIDO (
        param_id_pedido IN  NUMBER,
        param_total     OUT NUMBER,
        param_descuento OUT NUMBER
    );

END PKG_VENTAS;
/

CREATE OR REPLACE PACKAGE BODY PKG_VENTAS IS

    PROCEDURE SP_FACTURAR_PEDIDO (
        param_id_pedido IN  NUMBER,
        param_total     OUT NUMBER,
        param_descuento OUT NUMBER
    ) IS
        vn_id_cliente       PEDIDO.id_cliente%TYPE;
        vv_estado           PEDIDO.estado%TYPE;
        vn_bloqueo_cliente  CLIENTE.id_cliente%TYPE;
        vn_subtotal         NUMBER := 0;
        vn_cupo_disponible  NUMBER;

        CURSOR cur_detalle_pedido IS
            SELECT subtotal
              FROM DETALLE_PEDIDO
             WHERE id_pedido = param_id_pedido;
    BEGIN
        
        SAVEPOINT sp_inicio_facturacion;

        
        BEGIN
            SELECT id_cliente, estado
              INTO vn_id_cliente, vv_estado
              FROM PEDIDO
             WHERE id_pedido = param_id_pedido
               FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20050, 'El pedido indicado no existe');
        END;

        IF vv_estado <> 'BORRADOR' THEN
            RAISE_APPLICATION_ERROR(-20051, 'El pedido no se encuentra en estado BORRADOR');
        END IF;

        FOR r_detalle IN cur_detalle_pedido LOOP
            vn_subtotal := vn_subtotal + r_detalle.subtotal;
        END LOOP;

        IF vn_subtotal = 0 THEN
            RAISE_APPLICATION_ERROR(-20052, 'El pedido no contiene lineas para facturar');
        END IF;

  
        SELECT id_cliente
          INTO vn_bloqueo_cliente
          FROM CLIENTE
         WHERE id_cliente = vn_id_cliente
           FOR UPDATE;

        param_descuento := FN_CALCULAR_DESCUENTO(vn_id_cliente, vn_subtotal);
        param_total     := vn_subtotal - param_descuento;

        vn_cupo_disponible := FN_CUPO_DISPONIBLE(vn_id_cliente);

        IF vn_cupo_disponible < param_total THEN
            RAISE_APPLICATION_ERROR(-20053, 'El cliente no tiene cupo suficiente para facturar el pedido');
        END IF;

        UPDATE PEDIDO
           SET total  = param_total,
               estado = 'CONFIRMADO'
         WHERE id_pedido = param_id_pedido;

        UPDATE CLIENTE
           SET saldo_pendiente = saldo_pendiente + param_total
         WHERE id_cliente = vn_id_cliente;


    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO sp_inicio_facturacion;

            SP_REGISTRAR_ERROR(
                'PKG_VENTAS.SP_FACTURAR_PEDIDO',
                'Pedido: ' || param_id_pedido
            );

            RAISE;
    END SP_FACTURAR_PEDIDO;

END PKG_VENTAS;
/