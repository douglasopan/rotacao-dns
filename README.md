# Rotação DNS

Aplicativo de código aberto para medir serviços DNS IPv4 e alternar a configuração de um adaptador de rede no Windows 10/11 x64.

## Como usar

- **Só testar**: mede os serviços sem mudar o DNS. O ranking usa a mediana do IPv4 principal; o secundário desempata.
- **Iniciar**: usa o mais rápido que passou nos testes. Com dois serviços marcados, alterna só entre esses dois e testa somente o alvo da próxima troca.
- **Intercalar com DNS do Windows**: insere uma fase com DNS automático da rede (DHCP). Desmarque para alternar somente entre as opções da lista. Clique em **Parar e restaurar** antes de mudar esta opção.
- **Parar e restaurar**: devolve a configuração que existia antes de iniciar, manual ou automática.
- **Adicionar/Remover**: edita a lista local. Use os endereços principal e secundário do mesmo provedor **e do mesmo perfil de serviço**. A ordem cadastrada é preservada. O programa não escolhe um IP de cada linha.
- **Abrir com o Windows** e **Manter na bandeja** são independentes. A primeira não inicia a rotação. No ícone da bandeja, **Sair e restaurar** encerra de verdade.
- Clique em qualquer cabeçalho para ordenar. Clique novamente para inverter.

O teste mede resposta DNS, não velocidade da conexão. A etapa automática usa o que a rede fornecer; ela pode oferecer uma combinação diferente. Alterar o DNS pode afetar nomes locais, privacidade e filtros. Não use em redes que você não administra sem autorização. O programa pede permissão de administrador apenas para alterar ou restaurar DNS e não altera IPv6. O executável não tem assinatura digital.

## Compilação

Em Linux x64, com Python 3 e GNU binutils (`as`, `readelf`, `nm` e `objcopy`):

```sh
python3 build.py
gcc -Wall -Wextra -Werror -O2 test_launcher.c -o /tmp/rotacao-dns-test
/tmp/rotacao-dns-test
```

O resultado é `RotacaoDNS-Bandeja.exe`. O executável usa o Windows PowerShell e Windows Forms incluídos no Windows. Em versões compatíveis do Windows 11, a interface tenta usar o material de fundo do sistema; caso contrário mantém o tema em degradê.

A compilação e o lançador foram verificados com chamadas Windows simuladas. A janela, o efeito visual e a alteração real de DNS ainda precisam ser testados no Windows. O teste PowerShell de ordenação pode ser executado separadamente, sem fazer alterações de rede.

## Licença

MIT. Veja [LICENSE](LICENSE). A arte do ícone é gerada pelo código em `brand.py`.
