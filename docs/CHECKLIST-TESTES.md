# Checklist de testes manuais

Roteiro para testar cada versão nos dois Macs antes de juntar na `main`. Os testes automáticos (`swift test`) cobrem as regras; este roteiro cobre o que só dá para ver no Mac de verdade.

Marque cada item com ✅ (funcionou), ❌ (não funcionou) ou — (não se aplica a este Mac).

| Item | MacBook Pro 2017 (Intel) | Mac mini M2 |
| --- | --- | --- |
| **Instalação** | | |
| O app abre sem aviso de erro | | |
| As boas-vindas aparecem na primeira abertura | | |
| Pedido de senha aparece uma vez só ao ativar | | |
| Acesso Total ao Disco: o botão abre o painel certo dos Ajustes | | |
| **Bateria** | | |
| Limite de 80% segura a carga | | — |
| "Carregar até 100%" enche e volta ao limite | | — |
| Pronto em horário marcado: com o Mac acordado, chega a 100% no horário e o limite volta 1 hora depois | | — |
| Pausa por calor: com 40 °C ou mais a carga para, e volta abaixo de 37 °C | | — |
| Pausa por calor: colocar o Mac para dormir durante a pausa devolve o teto (ver o log do serviço) | | — |
| Capacidade ao longo do tempo: o gráfico aparece no segundo dia e continua lá ao reabrir o app | | — |
| Calibração: o cartão mostra etapas, tempo que falta e, no fim, a capacidade antes e depois | | — |
| Calibração: tirar o cabo na última etapa pede a tomada de novo e a hora recomeça | | — |
| Calibração: começar outra e cancelar mantém a data da última | | — |
| O módulo Bateria não aparece no Mac sem bateria | — | |
| **Monitor** | | |
| CPU e memória parecidas com o Monitor de Atividade | | |
| Disco livre igual ao do Finder (Obter Informações) | | |
| Apps que mais gastam: ordem e números parecidos com os do Monitor de Atividade | | |
| Temperatura aparece (ou some sem erro, se o Mac não informar) | | |
| **Limpeza** | | |
| O scan termina em menos de 1 minuto | | |
| A lista mostra só caches, logs, lixeira e sobras de ferramentas | | |
| Itens limpos vão para a Lixeira (os que forem de mover) | | |
| Desfazer no Histórico devolve os arquivos | | |
| **Desinstalador** | | |
| Remover um app de teste leva junto as sobras em ~/Library | | |
| **Inicialização** | | |
| A lista mostra os itens de ~/Library/LaunchAgents e /Library | | |
| Desativar um item faz ele parar de abrir no próximo login | | |
| **Manutenção** | | |
| Cada rotina mostra o resultado no fim | | |
| **Segurança** | | |
| Status de FileVault, firewall, Gatekeeper e Time Machine batem com os Ajustes | | |
| **Scan inteligente** | | |
| Um clique em Resolver aplica só o que é seguro | | |
| **Desinstalar o app** | | |
| "Remover o serviço" devolve a carga a 100% e apaga os arquivos | | |

## Onde olhar quando algo der errado

```bash
tail -f /var/log/brizza-helper.log     # serviço (root)
log stream --predicate 'subsystem == "com.luciocw.brizzacare"'   # app
```
