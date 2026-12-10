# Modelo de dados

```mermaid
erDiagram
    ESPECIALIDADES ||--o{ MEDICOS : possui
    MEDICOS ||--o{ CONSULTAS : atende
    PACIENTES ||--o{ CONSULTAS : agenda
    CONVENIOS ||--o{ PACIENTES : cobre
    CONVENIOS ||--o{ CONSULTAS : "paga (repasse)"
    CONSULTAS ||--o{ PRESCRICOES : gera
    CONSULTAS ||--o| PAGAMENTOS : recebe

    ESPECIALIDADES {
        smallint id PK
        varchar nome UK
        interval duracao_padrao
    }
    MEDICOS {
        int id PK
        varchar nome
        varchar crm "UK (crm, uf_crm)"
        char uf_crm
        smallint especialidade_id FK
        numeric valor_consulta
        boolean ativo
    }
    PACIENTES {
        int id PK
        varchar nome
        char cpf UK
        date data_nascimento
        smallint convenio_id FK
        varchar carteirinha
    }
    CONVENIOS {
        smallint id PK
        varchar nome UK
        numeric percentual_repasse
    }
    CONSULTAS {
        bigint id PK
        int paciente_id FK
        int medico_id FK
        tstzrange periodo "EXCLUDE: sem sobreposição por médico"
        status_consulta status
        smallint convenio_id FK
        numeric valor
    }
    PRESCRICOES {
        bigint id PK
        bigint consulta_id FK
        varchar medicamento
        varchar posologia
    }
    PAGAMENTOS {
        bigint id PK
        bigint consulta_id "FK, UK"
        forma_pagamento forma
        numeric valor
    }
    AUDITORIA {
        bigint id PK
        text tabela
        text operacao
        jsonb dados_antes
        jsonb dados_depois
    }
```

## Regras garantidas pelo banco

| Regra | Como |
|---|---|
| Médico não pode ter duas consultas no mesmo horário | `EXCLUDE USING gist (medico_id WITH =, periodo WITH &&)` com `btree_gist` |
| Horário cancelado volta a ficar livre | `WHERE (status IN (...))` na própria constraint EXCLUDE |
| Agendamento só no futuro, de segunda a sábado, 08h–18h | `fn_agendar_consulta` |
| Valor da consulta: particular paga o valor do médico, convênio paga 0 no ato | `fn_agendar_consulta` |
| Status final (realizada/cancelada/faltou) não muda mais | trigger `tg_valida_status_consulta` |
| Consulta futura não pode ser marcada como realizada | trigger `tg_valida_status_consulta` |
| Pagamento de convênio usa o percentual de repasse | procedure `pr_finalizar_consulta` |
| Toda alteração em consultas/pagamentos é auditada | trigger `fn_auditoria` com `to_jsonb(OLD/NEW)` |
| CPF com 11 dígitos, e-mail válido, convênio exige carteirinha | `CHECK` constraints |
