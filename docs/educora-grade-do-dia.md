# Educora — "Minha grade de hoje" pelo WhatsApp

Todo dia, às 6h (horário local), o professor que ativou o aviso recebe pelo WhatsApp a lista
das suas aulas do dia. Se a grade mudar depois disso (substituição, troca de sala, horário),
só os professores afetados recebem um aviso com o que mudou.

## De onde vêm os dados

| Informação | Onde fica | Quem cadastra |
|---|---|---|
| Aulas de cada dia (1ª, 2ª aula…) e professor | **Quadro de aulas** do i-Diário (já existia) | Escola |
| Horário de início e fim de cada aula | **Grade do dia → Horário das aulas** (novo) | Escola, uma vez por turno |
| Sala da turma | **Grade do dia → Salas** (novo) | Escola |
| Substituição com período | **Grade do dia → Substituições** (novo) | Direção/secretaria |
| Sábado (ou outro dia) letivo e qual grade segue | Calendário letivo (evento "extra") + **Grade do dia → Dias letivos extras** (novo) | Escola |
| Feriados, recessos | Calendário letivo do i-Diário (já existia) | Escola |
| Telefone do professor | **Meu perfil** do i-Diário (já existia) | Professor |
| Aviso ativado ou não | **Meu perfil → Receber minha grade do dia pelo WhatsApp** (novo) | Professor |

A mensagem contém só a grade (horário, disciplina, turma, escola, sala). Nunca dados de alunos.

## Modos de envio

| Modo | O que acontece |
|---|---|
| `simulation` (padrão) | Monta a mensagem e registra a prévia. **Nada sai.** |
| `test` | Envia **somente** para o número de teste (`EDUCORA_WHATSAPP_TEST_PHONE`), qualquer que seja o professor. |
| `production` | Envia para o celular de cada professor que ativou o aviso. **Só a secretaria/administrador liga.** |

Situações de cada envio: *Simulada*, *Pendente*, *Aceita pela W-API* (a API recebeu; ainda não é
confirmação de entrega), *Falhou*, *Resultado incerto* (tempo esgotado: conferir com o professor
antes de reenviar) e *Não enviada* (sem aula ou telefone inválido).

## Comandos (PowerShell, com o Docker Desktop aberto)

Se o PowerShell não reconhecer `docker`, rode antes:

```powershell
$env:Path += ";C:\Program Files\Docker\Docker\resources\bin"
```

Cada comando abaixo demora 1 a 3 minutos para começar (o Rails inicia antes).

**1. Criar professores e aulas fictícios (só na primeira vez)**

```powershell
docker exec idiario-puma bundle exec rake educora:grade:dados_demo
```

**2. Ver a mensagem que seria enviada** (qualquer data e professor; mesma lógica das 6h)

```powershell
docker exec -e DATA=2026-12-01 -e PROFESSOR=Ana idiario-puma bundle exec rake educora:grade:simular
```

Se a grade estiver vazia, o comando mostra o motivo (ex.: "dia não letivo", "professor sem aula nesta data").

**3. Rodar todos os testes automáticos** (dados fictícios, nada fica gravado, nenhuma mensagem sai)

```powershell
docker exec idiario-puma bundle exec rake educora:grade:cenarios
```

**4. Testar no seu próprio WhatsApp**

1. No arquivo `c:\Escolar\i-diario\.env`, coloque:
   ```
   EDUCORA_WHATSAPP_MODE=test
   EDUCORA_WHATSAPP_TEST_PHONE=11999999999   (seu celular com DDD)
   WAPI_INSTANCE_ID=(ID da sua instância na W-API)
   WAPI_TOKEN=(token da sua instância)
   ```
2. Recrie os serviços para lerem o `.env`:
   ```powershell
   cd c:\Escolar\i-diario
   docker compose up -d puma sidekiq
   ```
3. Confira a configuração e a conexão com a W-API:
   ```powershell
   docker exec idiario-puma bundle exec rake educora:grade:status
   ```
4. Envie a grade de um professor fictício para o seu número:
   ```powershell
   docker exec -e DATA=2026-12-01 -e PROFESSOR=Ana idiario-puma bundle exec rake educora:grade:enviar
   ```

**5. Conferir se o agendador está funcionando**

```powershell
docker logs idiario-sidekiq --since 10m | Select-String "Educora"
docker exec idiario-puma bundle exec rake educora:grade:status
```

O "relógio" roda a cada minuto dentro do Sidekiq. Às 6h ele registra a grade do dia; depois,
a cada 10 minutos até as 22h, procura alterações. Também dá para ver a fila em
http://localhost:3000/sidekiq (agendados: `Educora::ScheduleTickWorker`).

**6. Ativar os envios reais (quando decidir)**

No `.env`: `EDUCORA_WHATSAPP_MODE=production` (com `WAPI_INSTANCE_ID` e `WAPI_TOKEN`), depois
`docker compose up -d puma sidekiq`. Só recebe quem ativou o aviso em "Meu perfil" e tem celular válido.

## Telas

- Professor: **Meu perfil → "Receber minha grade do dia pelo WhatsApp"** (endereço `/educora/minha-grade`).
- Direção/secretaria: **Quadro de aulas → botão "Grade do dia"** (endereço `/educora/grade-do-dia`).
  Usa a mesma permissão do Quadro de aulas; cada perfil vê só a própria escola (administrador vê todas).

## Proteções

- Um envio por rede + professor + data + modo (chave única no banco). Duas execuções juntas não duplicam.
- Avisos de alteração são separados e só saem se a grade realmente mudou (uma vez por versão da grade).
- Tempo esgotado na W-API vira "resultado incerto": não há reenvio automático.
- Logs e telas mostram o telefone mascarado (55 11 9****-4321). Token nunca aparece.
- Credenciais só em variáveis de ambiente do servidor (`.env`, fora do Git).

## Pendente de validação real

- Envio real pela W-API (os códigos de erro da W-API não são documentados; qualquer resposta fora de 2xx é tratada como falha).
- Confirmação de entrega (webhook da W-API) ainda não configurada: o sistema registra "aceita pela API", não "entregue".
- Um fuso por instalação (`EDUCORA_TIME_ZONE`); redes em fusos diferentes precisam de instalações separadas.
