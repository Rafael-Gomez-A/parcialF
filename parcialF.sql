-- xtablas

DROP TABLE IF EXISTS Consentimiento;
DROP TABLE IF EXISTS PoliticaTratamiento;

DELETE FROM Empleado WHERE IdPersona IN ('1','2','3','4');
DELETE FROM Persona WHERE IdPersona IN ('1','2','3','4');
DELETE FROM Local WHERE IdLocal = 1;
ALTER TABLE IF EXISTS Empleado DROP COLUMN IF EXISTS TipoDocumento;
ALTER TABLE IF EXISTS Empleado DROP COLUMN IF EXISTS NumeroDocumento;
DROP FUNCTION IF EXISTS sp_consentimiento_adicionar(VARCHAR, INT, JSONB);
DROP FUNCTION IF EXISTS sp_consentimiento_revocar(INT, DATE);
DROP FUNCTION IF EXISTS fn_consentimiento_reporte();
DROP FUNCTION IF EXISTS fn_cons_insert_auto() CASCADE;
DROP FUNCTION IF EXISTS fn_cons_reemplazar() CASCADE;
DROP FUNCTION IF EXISTS fn_cons_update_valida() CASCADE;
DROP FUNCTION IF EXISTS fn_version_vigente();
DROP FUNCTION IF EXISTS fn_detalle_valido(JSONB);
DROP FUNCTION IF EXISTS fn_uso_autorizado(JSONB, TEXT);
DROP DOMAIN IF EXISTS Testadoconsentimiento;

-- Dominios
CREATE DOMAIN Testadoconsentimiento AS VARCHAR(20)
CHECK (VALUE IN ('VIGENTE', 'REEMPLAZADO', 'REVOCADO'));


ALTER TABLE Empleado ADD COLUMN TipoDocumento public.Tid;
ALTER TABLE Empleado ADD COLUMN NumeroDocumento INT;

-- Tablas
CREATE TABLE PoliticaTratamiento (
    NumVersion INT  NOT NULL,
    FechaVigencia DATE NOT NULL
);

CREATE TABLE Consentimiento (
    IdConsentimiento INT NOT NULL,
    FechaOtorgamiento DATE NOT NULL,
    Estado Testadoconsentimiento NOT NULL,
    FechaRevocacion DATE,
    detalle_consentimiento JSONB NOT NULL,
    NumVersion INT  NOT NULL,
    TipoDocumento public.Tid NOT NULL,
    NumeroDocumento INT NOT NULL
);

-- restricciones declarativas

ALTER TABLE Consentimiento ADD CONSTRAINT pk_consentimiento PRIMARY KEY (IdConsentimiento);
ALTER TABLE Consentimiento ALTER COLUMN IdConsentimiento ADD GENERATED ALWAYS AS IDENTITY;
ALTER TABLE Consentimiento ALTER COLUMN FechaOtorgamiento SET DEFAULT CURRENT_DATE;
ALTER TABLE Consentimiento ALTER COLUMN Estado SET DEFAULT 'VIGENTE';
ALTER TABLE Consentimiento ADD CONSTRAINT uk_consentimiento_titular_version
    UNIQUE (TipoDocumento, NumeroDocumento, NumVersion);
ALTER TABLE Consentimiento ADD CONSTRAINT fk_consentimiento_politica
    FOREIGN KEY (NumVersion) REFERENCES PoliticaTratamiento (NumVersion);
ALTER TABLE Consentimiento ADD CONSTRAINT fk_consentimiento_empleado
    FOREIGN KEY (TipoDocumento, NumeroDocumento)
    REFERENCES Empleado (TipoDocumento, NumeroDocumento) ON DELETE CASCADE;

--tuplas

ALTER TABLE Consentimiento ADD CONSTRAINT ck_consentimiento_detalle
CHECK (    detalle_consentimiento->>'canal' IN ('WEB','APP','PRESENCIAL','TELEFONICO')
  AND jsonb_array_length(detalle_consentimiento->'usos') = 4
  AND detalle_consentimiento->'usos' @> '[{"uso":"PRESTAR_SERVICIO","autorizado":true}]'
  AND detalle_consentimiento->'usos' @> '[{"uso":"ENVIAR_PUBLICIDAD"}]'
  AND detalle_consentimiento->'usos' @> '[{"uso":"GENERAR_ESTADISTICAS"}]'
  AND detalle_consentimiento->'usos' @> '[{"uso":"COMPARTIR_CON_TERCEROS"}]');

ALTER TABLE Consentimiento ADD CONSTRAINT ck_consentimiento_revocacion
    CHECK (   (Estado =  'REVOCADO' AND FechaRevocacion IS NOT NULL
               AND FechaRevocacion >= FechaOtorgamiento)
           OR (Estado <> 'REVOCADO' AND FechaRevocacion IS NULL));

-- disparadores

-- Version vigente la de mayor fecha de vigencia que no sea mayor a hoy
CREATE OR REPLACE FUNCTION fn_version_vigente() RETURNS INT AS $$
    SELECT NumVersion
      FROM PoliticaTratamiento
     WHERE FechaVigencia <= CURRENT_DATE
     ORDER BY FechaVigencia DESC
     LIMIT 1;
$$ LANGUAGE sql STABLE;

-- id, fecha, estado y version se asignan solos
CREATE OR REPLACE FUNCTION fn_cons_insert_auto() RETURNS TRIGGER AS $$
BEGIN
    NEW.FechaOtorgamiento := CURRENT_DATE;
    NEW.Estado            := 'VIGENTE';
    NEW.FechaRevocacion   := NULL;
    NEW.NumVersion        := fn_version_vigente();
    IF NEW.NumVersion IS NULL THEN
        RAISE EXCEPTION 'No hay una version de la politica vigente a la fecha %', CURRENT_DATE;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER trg_cons_insert_auto
    BEFORE INSERT ON Consentimiento
    FOR EACH ROW EXECUTE FUNCTION fn_cons_insert_auto();

-- los vigentes anteriores pasan a REEMPLAZADO
CREATE OR REPLACE FUNCTION fn_cons_reemplazar() RETURNS TRIGGER AS $$
BEGIN
    UPDATE Consentimiento
       SET Estado = 'REEMPLAZADO'
     WHERE TipoDocumento   = NEW.TipoDocumento
       AND NumeroDocumento = NEW.NumeroDocumento
       AND Estado = 'VIGENTE'
       AND IdConsentimiento <> NEW.IdConsentimiento;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER trg_cons_reemplazar
    AFTER INSERT ON Consentimiento
    FOR EACH ROW EXECUTE FUNCTION fn_cons_reemplazar();

-- poblar

INSERT INTO Local (IdLocal, Direccion, Telefono, Horario)
VALUES (1, 'Calle 1 # 2-3', '3000000000', '8am-10pm');

INSERT INTO Persona (IdPersona, Nombre, Apellido, Telefono, Correo, Direccion) VALUES
 ('1', 'Rafael',  'Rojas',  '3001110001', 'rafael.consent@correo.com',  'Calle 10 # 1-1'),
 ('2', 'Ricardo', 'Mora',   '3001110002', 'ricardo.consent@correo.com', 'Calle 20 # 2-2'),
 ('3', 'Juanita', 'Suarez', '3001110003', 'juanita.consent@correo.com', 'Calle 30 # 3-3');

INSERT INTO Empleado (IdPersona, FechaContratacion, Salario, Cargo, IdLocal, TipoDocumento, NumeroDocumento) VALUES
 ('1', '2024-01-10', 2000000, 'mesero', 1, 'cedula', 1000000001),
 ('2', '2024-02-10', 2000000, 'mesero', 1, 'cedula', 1000000002),
 ('3', '2024-03-10', 2000000, 'mesero', 1, 'cedula extranjera', 1000000003);

INSERT INTO PoliticaTratamiento (NumVersion, FechaVigencia) VALUES
 (1, DATE '2025-01-01'),
 (2, DATE '2026-01-01');

ALTER TABLE Consentimiento DISABLE TRIGGER USER;

INSERT INTO Consentimiento
    (FechaOtorgamiento, Estado, FechaRevocacion, detalle_consentimiento, NumVersion, TipoDocumento, NumeroDocumento)
VALUES
 ('2025-02-10', 'REEMPLAZADO', NULL,
  '{"canal":"WEB","usos":[{"uso":"PRESTAR_SERVICIO","autorizado":true},{"uso":"ENVIAR_PUBLICIDAD","autorizado":false},{"uso":"GENERAR_ESTADISTICAS","autorizado":true},{"uso":"COMPARTIR_CON_TERCEROS","autorizado":false}]}'::jsonb,
  1, 'cedula', 1000000001),
 ('2026-02-15', 'VIGENTE', NULL,
  '{"canal":"WEB","usos":[{"uso":"PRESTAR_SERVICIO","autorizado":true},{"uso":"ENVIAR_PUBLICIDAD","autorizado":true},{"uso":"GENERAR_ESTADISTICAS","autorizado":true},{"uso":"COMPARTIR_CON_TERCEROS","autorizado":true}],"observacion":"Acepta la nueva politica"}'::jsonb,
  2, 'cedula', 1000000001),
 ('2025-03-05', 'REVOCADO', '2025-09-01',
  '{"canal":"PRESENCIAL","usos":[{"uso":"PRESTAR_SERVICIO","autorizado":true},{"uso":"ENVIAR_PUBLICIDAD","autorizado":true},{"uso":"GENERAR_ESTADISTICAS","autorizado":false},{"uso":"COMPARTIR_CON_TERCEROS","autorizado":true}],"observacion":"Firmado en el local"}'::jsonb,
  1, 'cedula', 1000000002),
 ('2026-03-10', 'VIGENTE', NULL,
  '{"canal":"WEB","usos":[{"uso":"PRESTAR_SERVICIO","autorizado":true},{"uso":"ENVIAR_PUBLICIDAD","autorizado":false},{"uso":"GENERAR_ESTADISTICAS","autorizado":true},{"uso":"COMPARTIR_CON_TERCEROS","autorizado":true}]}'::jsonb,
  2, 'cedula', 1000000002),
 ('2025-06-20', 'VIGENTE', NULL,
  '{"canal":"TELEFONICO","usos":[{"uso":"PRESTAR_SERVICIO","autorizado":true},{"uso":"ENVIAR_PUBLICIDAD","autorizado":false},{"uso":"GENERAR_ESTADISTICAS","autorizado":false},{"uso":"COMPARTIR_CON_TERCEROS","autorizado":true}]}'::jsonb,
  1, 'cedula extranjera', 1000000003);

ALTER TABLE Consentimiento ENABLE TRIGGER USER;

DELETE FROM Consentimiento;
DELETE FROM PoliticaTratamiento;
DELETE FROM Empleado WHERE IdPersona IN ('1','2','3');
DELETE FROM Persona WHERE IdPersona IN ('1','2','3');
DELETE FROM Local WHERE IdLocal = 1;

-- quitar un consentimiento
CREATE OR REPLACE FUNCTION sp_consentimiento_revocar(p_id INT, p_fecha DATE)
RETURNS VOID AS $$
BEGIN
    UPDATE Consentimiento
       SET Estado = 'REVOCADO', FechaRevocacion = p_fecha
     WHERE IdConsentimiento = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Consentimiento % no existe', p_id;
    END IF;
END;
$$ LANGUAGE plpgsql;

-- Consultar el reporte del punto 4
CREATE OR REPLACE FUNCTION fn_consentimiento_reporte()
RETURNS TABLE (canal TEXT, version_politica INT, total BIGINT) AS $$
    SELECT c.detalle_consentimiento->>'canal', c.NumVersion, COUNT(*)
      FROM Consentimiento c
     WHERE c.Estado = 'VIGENTE'
       AND fn_uso_autorizado(c.detalle_consentimiento, 'COMPARTIR_CON_TERCEROS')
     GROUP BY c.detalle_consentimiento->>'canal', c.NumVersion
     ORDER BY 3 DESC, 1, 2;
$$ LANGUAGE sql STABLE;

-- consulta
SELECT c.detalle_consentimiento->>'canal' AS canal,
       c.NumVersion                       AS version_politica,
       COUNT(*)                           AS total
  FROM Consentimiento c
 WHERE c.Estado = 'VIGENTE'
   AND fn_uso_autorizado(c.detalle_consentimiento, 'COMPARTIR_CON_TERCEROS')
 GROUP BY c.detalle_consentimiento->>'canal', c.NumVersion
 ORDER BY total DESC, canal, version_politica;

--modelo de datos

-- Adicionar un consentimiento
CREATE OR REPLACE FUNCTION sp_consentimiento_adicionar(
    p_tipodoc  VARCHAR,

-- prueba

BEGIN;

CREATE TEMP TABLE resultados ()