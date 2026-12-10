# Third-Party Notices

Este repositório não redistribui código de terceiros. Dependências
externas são declaradas em `external/manifest.json` e baixada da origem oficial
para `external/.cache/`, ignorado pelo Git.

## sp_WhoIsActive

| Campo | Valor |
|---|---|
| Autor | Adam Machanic |
| Origem | https://github.com/amachanic/sp_whoisactive |
| Licença | GPL-3.0-only |
| Instalação | `master` |
| Versionado aqui | Não |
| Modificado | Não |

### Por que os exemplos deste repositório continuam sob MIT

A GPLv3 cobre copiar, distribuir e modificar o programa. Executar está fora do
seu escopo: *"The act of running the Program is not restricted"*.

Os arquivos em `TROUBLESHOOTING-EVENTS/` contêm apenas
chamadas ao procedimento — `EXEC sp_WhoIsActive` com diferentes parâmetros.
São obra original deste repositório, sob a licença MIT do projeto.

Nenhum trecho do código-fonte de `sp_WhoIsActive` é copiado, adaptado ou
reproduzido aqui. Se algum dia isso for necessário, o arquivo em questão passa
a ser obra derivada e deve ser licenciado sob GPLv3, separadamente do restante.

### Instalação

    cd external
    .\fetch-external.ps1 -ResolvePins
    .\fetch-external.ps1

    sqlcmd -S <servidor> -E -b -I -C -d master -i external\.cache\sp-whoisactive\sp_WhoIsActive.sql

O procedimento é instalado em `master` para ficar acessível de qualquer banco,
que é o cenário dos exemplos.

## Licença deste repositório

MIT. Ver `LICENSE`. Aplicável apenas ao código original deste projeto.
