-- =====================================================================
-- Funções, procedures e triggers
-- =====================================================================
SET search_path TO clinica, public;

-- ---------------------------------------------------------------------
-- Atualiza automaticamente a coluna atualizado_em
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_atualizado_em()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.atualizado_em := now();
    RETURN NEW;
END;
$$;

CREATE TRIGGER tg_pacientes_atualizado_em BEFORE UPDATE ON pacientes
    FOR EACH ROW EXECUTE FUNCTION fn_atualizado_em();

CREATE TRIGGER tg_consultas_atualizado_em BEFORE UPDATE ON consultas
    FOR EACH ROW EXECUTE FUNCTION fn_atualizado_em();

-- ---------------------------------------------------------------------
-- Auditoria genérica: grava o antes/depois de cada alteração em JSONB
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_auditoria()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO auditoria (tabela, operacao, registro_id, dados_antes, dados_depois)
    VALUES (
        TG_TABLE_NAME,
        TG_OP,
        CASE WHEN TG_OP = 'DELETE' THEN OLD.id ELSE NEW.id END,
        CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END,
        CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END
    );
    RETURN COALESCE(NEW, OLD);
END;
$$;

CREATE TRIGGER tg_auditoria_consultas AFTER INSERT OR UPDATE OR DELETE ON consultas
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria();

CREATE TRIGGER tg_auditoria_pagamentos AFTER INSERT OR UPDATE OR DELETE ON pagamentos
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria();

-- ---------------------------------------------------------------------
-- Regras de transição de status da consulta
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_valida_status_consulta()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    IF OLD.status IN ('realizada', 'cancelada', 'faltou') THEN
        RAISE EXCEPTION 'Consulta % já está "%" e não pode mudar para "%"', OLD.id, OLD.status, NEW.status
            USING ERRCODE = 'check_violation';
    END IF;

    IF NEW.status IN ('realizada', 'faltou') AND lower(NEW.periodo) > now() THEN
        RAISE EXCEPTION 'Consulta % ainda não aconteceu; não pode ser marcada como "%"', OLD.id, NEW.status
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER tg_valida_status_consulta BEFORE UPDATE OF status ON consultas
    FOR EACH ROW EXECUTE FUNCTION fn_valida_status_consulta();

-- ---------------------------------------------------------------------
-- Idade em anos completos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_idade(nascimento DATE, referencia DATE DEFAULT current_date)
RETURNS INT LANGUAGE sql IMMUTABLE AS $$
    SELECT date_part('year', age(referencia, nascimento))::INT;
$$;

-- ---------------------------------------------------------------------
-- Agendamento: valida regras de negócio e calcula valor/duração
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_agendar_consulta(
    p_paciente_id INT,
    p_medico_id   INT,
    p_inicio      TIMESTAMPTZ,
    p_usar_convenio BOOLEAN DEFAULT TRUE
)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE
    v_medico     medicos%ROWTYPE;
    v_duracao    INTERVAL;
    v_convenio   SMALLINT;
    v_valor      NUMERIC(10,2);
    v_id         BIGINT;
    v_hora_local TIME;
BEGIN
    SELECT * INTO v_medico FROM medicos WHERE id = p_medico_id;
    IF NOT FOUND OR NOT v_medico.ativo THEN
        RAISE EXCEPTION 'Médico % inexistente ou inativo', p_medico_id USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF p_inicio < now() THEN
        RAISE EXCEPTION 'Não é possível agendar no passado' USING ERRCODE = 'check_violation';
    END IF;

    -- Atendimento de segunda a sábado, das 08:00 às 18:00 (horário de Brasília)
    v_hora_local := (p_inicio AT TIME ZONE 'America/Sao_Paulo')::TIME;
    IF extract(isodow FROM p_inicio AT TIME ZONE 'America/Sao_Paulo') = 7
       OR v_hora_local < TIME '08:00' OR v_hora_local >= TIME '18:00' THEN
        RAISE EXCEPTION 'Fora do horário de atendimento (seg–sáb, 08h–18h)' USING ERRCODE = 'check_violation';
    END IF;

    SELECT e.duracao_padrao INTO v_duracao FROM especialidades e WHERE e.id = v_medico.especialidade_id;

    IF p_usar_convenio THEN
        SELECT convenio_id INTO v_convenio FROM pacientes WHERE id = p_paciente_id;
    END IF;

    -- Pelo convênio o paciente não paga no ato; a clínica recebe o repasse depois.
    v_valor := CASE WHEN v_convenio IS NULL THEN v_medico.valor_consulta ELSE 0 END;

    INSERT INTO consultas (paciente_id, medico_id, periodo, convenio_id, valor)
    VALUES (p_paciente_id, p_medico_id, tstzrange(p_inicio, p_inicio + v_duracao, '[)'), v_convenio, v_valor)
    RETURNING id INTO v_id;

    RETURN v_id;
EXCEPTION
    WHEN exclusion_violation THEN
        RAISE EXCEPTION 'O médico já possui consulta nesse horário' USING ERRCODE = 'exclusion_violation';
END;
$$;

-- ---------------------------------------------------------------------
-- Procedure: registra o atendimento e o pagamento em uma única transação
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE pr_finalizar_consulta(
    p_consulta_id BIGINT,
    p_forma       forma_pagamento DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_consulta consultas%ROWTYPE;
    v_valor    NUMERIC(10,2);
BEGIN
    SELECT * INTO v_consulta FROM consultas WHERE id = p_consulta_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Consulta % não encontrada', p_consulta_id;
    END IF;

    UPDATE consultas SET status = 'realizada' WHERE id = p_consulta_id;

    IF v_consulta.convenio_id IS NOT NULL THEN
        SELECT round(m.valor_consulta * c.percentual_repasse / 100, 2)
          INTO v_valor
          FROM medicos m, convenios c
         WHERE m.id = v_consulta.medico_id AND c.id = v_consulta.convenio_id;
        INSERT INTO pagamentos (consulta_id, forma, valor) VALUES (p_consulta_id, 'convenio', v_valor);
    ELSE
        IF p_forma IS NULL OR p_forma = 'convenio' THEN
            RAISE EXCEPTION 'Informe a forma de pagamento da consulta particular';
        END IF;
        INSERT INTO pagamentos (consulta_id, forma, valor) VALUES (p_consulta_id, p_forma, v_consulta.valor);
    END IF;
END;
$$;
