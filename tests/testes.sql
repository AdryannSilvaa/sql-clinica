-- =====================================================================
-- Testes automatizados das regras do banco (rodam no GitHub Actions)
-- Cada bloco usa ASSERT ou captura a exceção esperada.
-- =====================================================================
SET search_path TO clinica, public;
\set ON_ERROR_STOP on

-- 1) Não permite duas consultas sobrepostas para o mesmo médico
DO $$
DECLARE v_inicio TIMESTAMPTZ := date_trunc('day', now()) + INTERVAL '30 days 13 hours';
BEGIN
    -- garante dia útil
    WHILE extract(isodow FROM v_inicio AT TIME ZONE 'America/Sao_Paulo') = 7 LOOP
        v_inicio := v_inicio + INTERVAL '1 day';
    END LOOP;

    PERFORM fn_agendar_consulta(1, 2, v_inicio);
    BEGIN
        PERFORM fn_agendar_consulta(2, 2, v_inicio + INTERVAL '10 minutes');
        RAISE EXCEPTION 'FALHOU: deveria bloquear conflito de agenda';
    EXCEPTION WHEN exclusion_violation THEN
        RAISE NOTICE 'OK: conflito de agenda bloqueado';
    END;

    -- outro médico no mesmo horário é permitido
    PERFORM fn_agendar_consulta(2, 3, v_inicio);
    RAISE NOTICE 'OK: médicos diferentes no mesmo horário';
END $$;

-- 2) Consulta cancelada libera o horário
DO $$
DECLARE v_id BIGINT; v_inicio TIMESTAMPTZ := date_trunc('day', now()) + INTERVAL '31 days 14 hours';
BEGIN
    WHILE extract(isodow FROM v_inicio AT TIME ZONE 'America/Sao_Paulo') = 7 LOOP
        v_inicio := v_inicio + INTERVAL '1 day';
    END LOOP;
    v_id := fn_agendar_consulta(5, 4, v_inicio);
    UPDATE consultas SET status = 'cancelada' WHERE id = v_id;
    PERFORM fn_agendar_consulta(6, 4, v_inicio);
    RAISE NOTICE 'OK: horário liberado após cancelamento';
END $$;

-- 3) Não agenda no passado nem fora do expediente
DO $$
BEGIN
    BEGIN
        PERFORM fn_agendar_consulta(1, 1, now() - INTERVAL '1 day');
        RAISE EXCEPTION 'FALHOU: agendou no passado';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK: passado bloqueado';
    END;
    BEGIN
        PERFORM fn_agendar_consulta(1, 1, (date_trunc('day', now() AT TIME ZONE 'America/Sao_Paulo') + INTERVAL '40 days 22 hours') AT TIME ZONE 'America/Sao_Paulo');
        RAISE EXCEPTION 'FALHOU: agendou às 22h';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK: fora do expediente bloqueado';
    END;
END $$;

-- 4) Paciente de convênio não paga no ato; particular paga o valor do médico
DO $$
DECLARE v_conv BIGINT; v_part BIGINT; v_inicio TIMESTAMPTZ := date_trunc('day', now()) + INTERVAL '32 days 15 hours';
BEGIN
    WHILE extract(isodow FROM v_inicio AT TIME ZONE 'America/Sao_Paulo') = 7 LOOP
        v_inicio := v_inicio + INTERVAL '1 day';
    END LOOP;
    v_conv := fn_agendar_consulta(1, 5, v_inicio);                     -- paciente 1 tem convênio
    v_part := fn_agendar_consulta(3, 6, v_inicio);                     -- paciente 3 é particular
    ASSERT (SELECT valor FROM consultas WHERE id = v_conv) = 0, 'convênio deveria ter valor 0';
    ASSERT (SELECT valor FROM consultas WHERE id = v_part) = 180, 'particular deveria pagar 180';
    RAISE NOTICE 'OK: valores de convênio e particular';
END $$;

-- 5) Consulta futura não pode ser marcada como realizada; consulta finalizada não muda mais
DO $$
DECLARE v_id BIGINT;
BEGIN
    SELECT id INTO v_id FROM consultas WHERE lower(periodo) > now() AND status = 'agendada' LIMIT 1;
    BEGIN
        UPDATE consultas SET status = 'realizada' WHERE id = v_id;
        RAISE EXCEPTION 'FALHOU: marcou consulta futura como realizada';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK: consulta futura não pode ser realizada';
    END;

    SELECT id INTO v_id FROM consultas WHERE status = 'realizada' LIMIT 1;
    BEGIN
        UPDATE consultas SET status = 'cancelada' WHERE id = v_id;
        RAISE EXCEPTION 'FALHOU: alterou consulta já realizada';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK: consulta realizada é imutável';
    END;
END $$;

-- 6) Procedure de finalização gera pagamento com repasse do convênio
DO $$
DECLARE v_id BIGINT; v_valor NUMERIC;
BEGIN
    -- consulta passada ainda "agendada", com convênio (inserida direto para simular o histórico)
    INSERT INTO consultas (paciente_id, medico_id, periodo, convenio_id, valor)
    VALUES (1, 1, tstzrange(now() - INTERVAL '400 days', now() - INTERVAL '400 days' + INTERVAL '20 minutes', '[)'),
            (SELECT convenio_id FROM pacientes WHERE id = 1), 0)
    RETURNING id INTO v_id;

    CALL pr_finalizar_consulta(v_id);

    SELECT valor INTO v_valor FROM pagamentos WHERE consulta_id = v_id;
    ASSERT v_valor = round(180 * (SELECT percentual_repasse FROM convenios WHERE id = (SELECT convenio_id FROM pacientes WHERE id = 1)) / 100, 2),
        'repasse calculado incorretamente';
    ASSERT (SELECT status FROM consultas WHERE id = v_id) = 'realizada', 'status deveria ser realizada';
    RAISE NOTICE 'OK: finalização com repasse do convênio';
END $$;

-- 7) Auditoria registra as alterações
DO $$
BEGIN
    ASSERT (SELECT count(*) FROM auditoria WHERE tabela = 'consultas' AND operacao = 'UPDATE') > 0,
        'auditoria deveria registrar updates';
    RAISE NOTICE 'OK: auditoria registrando alterações';
END $$;

-- 8) Validações de cadastro
DO $$
BEGIN
    BEGIN
        INSERT INTO pacientes (nome, cpf, data_nascimento) VALUES ('Teste', '123', DATE '2000-01-01');
        RAISE EXCEPTION 'FALHOU: aceitou CPF inválido';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK: CPF com formato inválido rejeitado';
    END;
    BEGIN
        INSERT INTO pacientes (nome, cpf, data_nascimento, convenio_id) VALUES ('Teste', '99999999999', DATE '2000-01-01', 1);
        RAISE EXCEPTION 'FALHOU: aceitou convênio sem carteirinha';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK: convênio exige carteirinha';
    END;
END $$;

SELECT 'TODOS OS TESTES PASSARAM' AS resultado;
