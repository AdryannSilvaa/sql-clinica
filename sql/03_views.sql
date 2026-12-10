-- =====================================================================
-- Views para o dia a dia e para relatórios
-- =====================================================================
SET search_path TO clinica, public;

-- Agenda com nomes, já no fuso de Brasília
CREATE OR REPLACE VIEW vw_agenda AS
SELECT
    c.id                                                AS consulta_id,
    (lower(c.periodo) AT TIME ZONE 'America/Sao_Paulo')::DATE AS data,
    to_char(lower(c.periodo) AT TIME ZONE 'America/Sao_Paulo', 'HH24:MI') AS inicio,
    to_char(upper(c.periodo) AT TIME ZONE 'America/Sao_Paulo', 'HH24:MI') AS fim,
    m.nome                                              AS medico,
    e.nome                                              AS especialidade,
    p.nome                                              AS paciente,
    fn_idade(p.data_nascimento)                         AS idade,
    COALESCE(cv.nome, 'Particular')                     AS convenio,
    c.status
FROM consultas c
JOIN medicos m        ON m.id = c.medico_id
JOIN especialidades e ON e.id = m.especialidade_id
JOIN pacientes p      ON p.id = c.paciente_id
LEFT JOIN convenios cv ON cv.id = c.convenio_id;

-- Faturamento por mês e forma de pagamento
CREATE OR REPLACE VIEW vw_faturamento_mensal AS
SELECT
    date_trunc('month', pg.pago_em AT TIME ZONE 'America/Sao_Paulo')::DATE AS mes,
    pg.forma,
    count(*)        AS qtd_pagamentos,
    sum(pg.valor)   AS total
FROM pagamentos pg
GROUP BY 1, 2;

-- Indicadores por médico (materializada: cálculo pesado, atualizada sob demanda)
CREATE MATERIALIZED VIEW mv_indicadores_medicos AS
SELECT
    m.id                                                         AS medico_id,
    m.nome                                                       AS medico,
    e.nome                                                       AS especialidade,
    count(c.id)                                                  AS total_consultas,
    count(c.id) FILTER (WHERE c.status = 'realizada')            AS realizadas,
    count(c.id) FILTER (WHERE c.status = 'faltou')               AS faltas,
    round(100.0 * count(c.id) FILTER (WHERE c.status = 'faltou')
          / NULLIF(count(c.id) FILTER (WHERE c.status IN ('realizada', 'faltou')), 0), 1) AS taxa_falta_pct,
    COALESCE(sum(pg.valor), 0)                                   AS faturamento
FROM medicos m
JOIN especialidades e ON e.id = m.especialidade_id
LEFT JOIN consultas c  ON c.medico_id = m.id
LEFT JOIN pagamentos pg ON pg.consulta_id = c.id
GROUP BY m.id, m.nome, e.nome
WITH NO DATA;

CREATE UNIQUE INDEX ix_mv_indicadores_medicos ON mv_indicadores_medicos (medico_id);
