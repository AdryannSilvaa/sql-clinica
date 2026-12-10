-- =====================================================================
-- Dados de exemplo (fictícios) gerados com generate_series
-- =====================================================================
SET search_path TO clinica, public;

INSERT INTO especialidades (nome, duracao_padrao) VALUES
    ('Clínica Geral', INTERVAL '20 minutes'),
    ('Cardiologia',   INTERVAL '30 minutes'),
    ('Dermatologia',  INTERVAL '30 minutes'),
    ('Pediatria',     INTERVAL '30 minutes'),
    ('Ortopedia',     INTERVAL '40 minutes');

INSERT INTO convenios (nome, percentual_repasse) VALUES
    ('Saúde Mais', 70),
    ('Vida Plena', 65),
    ('Bem Estar',  80);

INSERT INTO medicos (nome, crm, uf_crm, especialidade_id, valor_consulta) VALUES
    ('Dra. Ana Ribeiro',     '123456', 'SP', 1, 180.00),
    ('Dr. Bruno Carvalho',   '234567', 'SP', 2, 350.00),
    ('Dra. Carla Mendes',    '345678', 'SP', 3, 300.00),
    ('Dr. Diego Fontes',     '456789', 'SP', 4, 250.00),
    ('Dra. Elisa Moura',     '567890', 'SP', 5, 320.00),
    ('Dr. Felipe Araújo',    '678901', 'SP', 1, 180.00);

-- 300 pacientes fictícios (CPF gerado só para preencher o campo, sem validade real)
INSERT INTO pacientes (nome, cpf, data_nascimento, telefone, email, convenio_id, carteirinha)
SELECT
    (ARRAY['Maria','José','Ana','João','Paula','Lucas','Juliana','Pedro','Fernanda','Rafael',
           'Camila','Gabriel','Larissa','Mateus','Beatriz','Thiago','Aline','Bruno','Letícia','Diego'])[1 + (g % 20)]
      || ' ' ||
    (ARRAY['Silva','Santos','Oliveira','Souza','Lima','Pereira','Costa','Rodrigues','Almeida','Nascimento'])[1 + ((g / 20) % 10)],
    lpad((10000000000 + g * 7919)::TEXT, 11, '0'),
    DATE '1950-01-01' + ((g * 97) % 25000),
    '(14) 9' || lpad((g * 31 % 100000000)::TEXT, 8, '0'),
    'paciente' || g || '@exemplo.com',
    CASE WHEN g % 3 = 0 THEN NULL ELSE 1 + (g % 3) END,
    CASE WHEN g % 3 = 0 THEN NULL ELSE 'CRT-' || lpad(g::TEXT, 6, '0') END
FROM generate_series(1, 300) AS g;

-- Consultas dos últimos 6 meses, em horários fixos por médico (sem conflito de agenda)
INSERT INTO consultas (paciente_id, medico_id, periodo, status, convenio_id, valor, criado_em)
SELECT
    p.id,
    m.id,
    tstzrange(inicio, inicio + e.duracao_padrao, '[)'),
    CASE WHEN (s.n % 13) = 0 THEN 'faltou'::status_consulta
         WHEN (s.n % 17) = 0 THEN 'cancelada'::status_consulta
         ELSE 'realizada'::status_consulta END,
    p.convenio_id,
    CASE WHEN p.convenio_id IS NULL THEN m.valor_consulta ELSE 0 END,
    inicio - INTERVAL '7 days'
FROM generate_series(0, 1079) AS s(n)
JOIN medicos m        ON m.id = 1 + (s.n % 6)
JOIN especialidades e ON e.id = m.especialidade_id
JOIN pacientes p      ON p.id = 1 + ((s.n * 37) % 300)
CROSS JOIN LATERAL (
    -- no máximo uma consulta por médico por dia (sem conflito), nos últimos 180 dias, entre 08h e 15h
    SELECT ((date_trunc('day', now() AT TIME ZONE 'America/Sao_Paulo') - INTERVAL '180 days'
             + (s.n / 6) * INTERVAL '1 day'
             + INTERVAL '8 hours' + ((s.n / 6) % 8) * INTERVAL '1 hour')
            AT TIME ZONE 'America/Sao_Paulo') AS inicio
) h
WHERE extract(isodow FROM h.inicio AT TIME ZONE 'America/Sao_Paulo') < 7;

-- Pagamentos das consultas realizadas
INSERT INTO pagamentos (consulta_id, forma, valor, pago_em)
SELECT
    c.id,
    CASE WHEN c.convenio_id IS NOT NULL THEN 'convenio'::forma_pagamento
         ELSE (ARRAY['pix','cartao_credito','cartao_debito','dinheiro']::forma_pagamento[])[1 + (c.id % 4)] END,
    CASE WHEN c.convenio_id IS NOT NULL THEN round(m.valor_consulta * cv.percentual_repasse / 100, 2)
         ELSE c.valor END,
    upper(c.periodo)
FROM consultas c
JOIN medicos m ON m.id = c.medico_id
LEFT JOIN convenios cv ON cv.id = c.convenio_id
WHERE c.status = 'realizada';

-- Algumas prescrições
INSERT INTO prescricoes (consulta_id, medicamento, posologia, dias)
SELECT c.id,
       (ARRAY['Dipirona 500mg','Amoxicilina 500mg','Loratadina 10mg','Ibuprofeno 400mg'])[1 + (c.id % 4)],
       'Tomar 1 comprimido a cada 8 horas',
       5 + (c.id % 5)
FROM consultas c
WHERE c.status = 'realizada' AND c.id % 3 = 0;

REFRESH MATERIALIZED VIEW mv_indicadores_medicos;
ANALYZE;
