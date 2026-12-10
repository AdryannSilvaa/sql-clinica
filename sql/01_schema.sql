-- =====================================================================
-- Clínica Médica — modelo de dados (PostgreSQL 16)
-- =====================================================================
-- Executar na ordem: 01_schema → 02_funcoes_triggers → 03_views → 04_dados
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS btree_gist;   -- necessário para a constraint EXCLUDE de agenda

CREATE SCHEMA IF NOT EXISTS clinica;
SET search_path TO clinica, public;

-- ---------------------------------------------------------------------
-- Tipos
-- ---------------------------------------------------------------------
CREATE TYPE status_consulta AS ENUM ('agendada', 'confirmada', 'realizada', 'cancelada', 'faltou');
CREATE TYPE forma_pagamento AS ENUM ('dinheiro', 'pix', 'cartao_debito', 'cartao_credito', 'convenio');

-- ---------------------------------------------------------------------
-- Cadastros
-- ---------------------------------------------------------------------
CREATE TABLE especialidades (
    id              SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nome            VARCHAR(80)  NOT NULL UNIQUE,
    duracao_padrao  INTERVAL     NOT NULL DEFAULT INTERVAL '30 minutes'
        CHECK (duracao_padrao BETWEEN INTERVAL '10 minutes' AND INTERVAL '2 hours')
);

CREATE TABLE medicos (
    id               INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nome             VARCHAR(120) NOT NULL,
    crm              VARCHAR(20)  NOT NULL,
    uf_crm           CHAR(2)      NOT NULL CHECK (uf_crm ~ '^[A-Z]{2}$'),
    especialidade_id SMALLINT     NOT NULL REFERENCES especialidades (id),
    valor_consulta   NUMERIC(10,2) NOT NULL CHECK (valor_consulta > 0),
    ativo            BOOLEAN      NOT NULL DEFAULT TRUE,
    criado_em        TIMESTAMPTZ  NOT NULL DEFAULT now(),
    UNIQUE (crm, uf_crm)
);

CREATE TABLE convenios (
    id                 SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nome               VARCHAR(80)  NOT NULL UNIQUE,
    percentual_repasse NUMERIC(5,2) NOT NULL CHECK (percentual_repasse BETWEEN 0 AND 100)
);

CREATE TABLE pacientes (
    id              INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nome            VARCHAR(120) NOT NULL,
    cpf             CHAR(11)     NOT NULL UNIQUE CHECK (cpf ~ '^[0-9]{11}$'),
    data_nascimento DATE         NOT NULL CHECK (data_nascimento > DATE '1900-01-01'),
    telefone        VARCHAR(20),
    email           VARCHAR(120) CHECK (email IS NULL OR email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    convenio_id     SMALLINT     REFERENCES convenios (id),
    carteirinha     VARCHAR(30),
    criado_em       TIMESTAMPTZ  NOT NULL DEFAULT now(),
    atualizado_em   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    -- quem tem convênio precisa informar a carteirinha
    CONSTRAINT ck_carteirinha CHECK (convenio_id IS NULL OR carteirinha IS NOT NULL)
);

-- ---------------------------------------------------------------------
-- Agenda
-- ---------------------------------------------------------------------
CREATE TABLE consultas (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    paciente_id  INT             NOT NULL REFERENCES pacientes (id),
    medico_id    INT             NOT NULL REFERENCES medicos (id),
    periodo      TSTZRANGE       NOT NULL,
    status       status_consulta NOT NULL DEFAULT 'agendada',
    convenio_id  SMALLINT        REFERENCES convenios (id),
    valor        NUMERIC(10,2)   NOT NULL CHECK (valor >= 0),
    observacoes  TEXT,
    criado_em    TIMESTAMPTZ     NOT NULL DEFAULT now(),
    atualizado_em TIMESTAMPTZ    NOT NULL DEFAULT now(),

    CONSTRAINT ck_periodo_valido CHECK (NOT isempty(periodo) AND lower_inc(periodo) AND NOT upper_inc(periodo)),

    -- Um médico não pode ter duas consultas ativas no mesmo horário.
    -- A constraint EXCLUDE com GiST impede sobreposição de intervalos — algo que UNIQUE não consegue.
    CONSTRAINT ex_medico_sem_conflito EXCLUDE USING gist (
        medico_id WITH =,
        periodo   WITH &&
    ) WHERE (status IN ('agendada', 'confirmada', 'realizada'))
);

CREATE INDEX ix_consultas_paciente ON consultas (paciente_id, lower(periodo) DESC);
CREATE INDEX ix_consultas_inicio   ON consultas (lower(periodo));

-- ---------------------------------------------------------------------
-- Atendimento e financeiro
-- ---------------------------------------------------------------------
CREATE TABLE prescricoes (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    consulta_id  BIGINT       NOT NULL REFERENCES consultas (id) ON DELETE CASCADE,
    medicamento  VARCHAR(120) NOT NULL,
    posologia    VARCHAR(255) NOT NULL,
    dias         SMALLINT     CHECK (dias > 0)
);

CREATE TABLE pagamentos (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    consulta_id  BIGINT          NOT NULL UNIQUE REFERENCES consultas (id),
    forma        forma_pagamento NOT NULL,
    valor        NUMERIC(10,2)   NOT NULL CHECK (valor > 0),
    pago_em      TIMESTAMPTZ     NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- Auditoria (preenchida por trigger)
-- ---------------------------------------------------------------------
CREATE TABLE auditoria (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tabela     TEXT        NOT NULL,
    operacao   TEXT        NOT NULL,
    registro_id BIGINT,
    dados_antes JSONB,
    dados_depois JSONB,
    usuario    TEXT        NOT NULL DEFAULT current_user,
    data       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_auditoria_tabela ON auditoria (tabela, registro_id);
