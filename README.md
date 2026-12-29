# Downgrade do Zabbix Agent 2 no Ubuntu 24.04

O script `downgrade-agent-zabbix.sh` instala a última versão **6.0.x disponível no repositório oficial**, preserva os arquivos existentes em `/etc/zabbix` e reinicia o serviço ao final. O objetivo é alinhar a série do agente à do proxy 6.0.49, em ambientes em que o agente foi atualizado para 7.0.32.

O destino é **6.0 LTS**, não 6.4. O script não exige que o agente tenha exatamente o mesmo patch 6.0.49 do proxy. O downgrade não garante, sozinho, a resolução de problemas de comunicação.

## Requisitos

- Ubuntu Server 24.04 com acesso root ou `sudo`.
- Zabbix Agent 2 instalado via APT/dpkg, na série 7.x, 6.4.x ou 6.0.x.
- Configuração existente em `/etc/zabbix/zabbix_agent2.conf`.
- Acesso aos repositórios Ubuntu configurados e a `https://repo.zabbix.com`.
- Janela para uma breve interrupção no monitoramento.

O script instala `curl`, `gnupg` e `ca-certificates` pelo APT. Não execute simultaneamente com outra instalação ou atualização de pacotes.

## 1. Baixar o script via internet (wget)

No terminal do Ubuntu Server, execute:

```bash
cd ~

wget -O downgrade-agent-zabbix.sh \
    https://raw.githubusercontent.com/nickcatsshild/downgrade-agent-zabbix/main/downgrade-agent-zabbix.sh
```

## 2. Preparar e validar

No terminal do Ubuntu:

```bash
cd ~

# Remove finais de linha, se existirem.
sed -i 's/\r$//' downgrade-agent-zabbix.sh

# Valida a sintaxe sem executar o downgrade.
bash -n downgrade-agent-zabbix.sh
```

Se a validação não retornar erros, execute o próximo passo. Como o arquivo será chamado com `bash`, não é necessário usar `chmod +x`.

## 3. Executar o downgrade

```bash
sudo bash ./downgrade-agent-zabbix.sh
```

O script executa estas etapas:

1. Valida o sistema operacional e a instalação atual.
2. Salva `/etc/zabbix`, `/etc/apt`, a lista de pacotes e os bloqueios existentes em um diretório protegido de backup.
3. Configura o repositório oficial 6.0 e a preferência APT para o Agent 2 e seus plugins.
4. Seleciona os pacotes 6.0.x do agente e dos plugins já instalados. Se algum plugin não tiver versão disponível, interrompe antes de parar o serviço.
5. Simula a instalação e baixa os pacotes antes da interrupção.
6. Para o agente, instala os pacotes e repõe os arquivos originais de `/etc/zabbix`, incluindo configuração, includes e PSK armazenados nessa pasta.
7. Confere a versão instalada de cada pacote e interrompe se algum plugin ainda estiver fora da série 6.0.
8. Bloqueia os pacotes com `apt-mark hold`, reinicia o serviço e verifica se ele permanece ativo após cinco segundos.

Os arquivos existentes fora de `/etc/zabbix` não fazem parte do backup de configuração do script. Os repositórios de outras versões não são removidos. O script não realiza downgrade do proxy ou do servidor Zabbix.

## 4. Conferir o resultado

```bash
zabbix_agent2 -V
sudo systemctl status zabbix-agent2 --no-pager -l
sudo journalctl -u zabbix-agent2 -n 50 --no-pager
apt-mark showhold
```

A versão deve começar com `6.0.` e o serviço deve estar `active (running)`. No frontend Zabbix, confirme que os itens desse host voltaram a receber dados pelo proxy. O estado ativo do serviço confirma apenas a execução local.

## 5. Localizar o script no Ubuntu Server

Se o download foi feito com `cd ~`, o arquivo estará na pasta pessoal do usuário que executou o download. Para conferir o caminho e o arquivo:

```bash
echo "$HOME"
ls -l "$HOME/downgrade-agent-zabbix.sh"
```

Para `root`, essa pasta normalmente é `/root`. Para `adm.segura`, normalmente é `/home/adm.segura`. Usar `sudo` para executar o script não move o arquivo para `/root`.

Se não souber onde ele foi salvo, procure nas pastas de usuários:

```bash
sudo find /home /root /tmp /opt -type f -name 'downgrade-agent-zabbix.sh' -print
```

Se não encontrar, faça uma busca no sistema de arquivos raiz (pode demorar; `-xdev` não pesquisa outros sistemas de arquivos montados):

```bash
sudo find / -xdev -type f -name 'downgrade-agent-zabbix.sh' -print 2>/dev/null
```

Use o caminho completo retornado. Por exemplo, se o resultado for `/home/adm.segura/downgrade-agent-zabbix.sh`:

```bash
sudo bash /home/adm.segura/downgrade-agent-zabbix.sh
```

Não é necessário executar novamente se o downgrade já foi concluído e validado.

## 6. Excluir o script depois de usar

Após confirmar o serviço ativo e a chegada dos dados no Zabbix, o arquivo `.sh` pode ser excluído. Isso não desinstala o agente, não altera o conf e não remove os bloqueios de atualização ou os backups.

Confira o caminho antes de excluir. Se o arquivo estiver na sua pasta pessoal:

```bash
ls -l "$HOME/downgrade-agent-zabbix.sh"
rm -i -- "$HOME/downgrade-agent-zabbix.sh"
```

O `rm -i` pede confirmação. Se estiver em outra pasta, use o caminho encontrado na busca. Exemplo:

```bash
sudo rm -i -- /home/adm.segura/downgrade-agent-zabbix.sh
```

Escolha o comando que corresponde ao arquivo encontrado. Exclua somente o `.sh`; mantenha os backups em `/var/backups/zabbix-agent2-XXXXXXXX/` para eventual recuperação.

## Backup e preservação do conf

O caminho exato é exibido durante a execução, no formato:

```text
/var/backups/zabbix-agent2-XXXXXXXX/
```

O diretório contém:

- `zabbix/`: cópia original de `/etc/zabbix`.
- `apt/`: cópia original de `/etc/apt`.
- `pacotes.txt`: inventário dos pacotes antes da alteração.
- `holds.txt`: bloqueios APT existentes antes da alteração.

O script repõe os arquivos originais após a instalação. Novos arquivos criados pelo pacote podem permanecer. Guarde o backup, pois ele pode conter chaves PSK e outros dados sensíveis.

## Se o agente não iniciar ou não comunicar

Consulte os erros:

```bash
sudo journalctl -u zabbix-agent2 -n 100 --no-pager
sudo tail -n 100 /var/log/zabbix/zabbix_agent2.log
```

O segundo comando depende de o agente utilizar esse arquivo de log. Parâmetros exclusivos da versão 7 podem impedir a inicialização em 6.0: o script preserva o conf, sem remover ou traduzir esses parâmetros automaticamente.

Se o serviço estiver ativo, confira o endereço do proxy em `Server` e `ServerActive`, o `Hostname`, a configuração TLS e as regras de rede. Nas verificações ativas, o agente se conecta ao proxy normalmente na porta TCP 10051; nas passivas, o proxy se conecta ao agente normalmente na porta TCP 10050. Considere as portas personalizadas do seu ambiente.

Em caso de falha na instalação, consulte o estado dos pacotes antes de tentar iniciar o serviço. **Não há rollback automático dos pacotes ou da configuração APT.**

## Atualizações futuras

O `apt-mark hold` bloqueia também atualizações corretivas da série 6.0. Planeje a liberação desses bloqueios quando for atualizar o agente.

Remover apenas o bloqueio não libera a migração para 7.x: a preferência em `/etc/apt/preferences.d/zabbix-agent2-60` continua selecionando a série 6.0. Revise essa preferência e o repositório antes de uma futura mudança de série.

## Validação realizada

O script não foi executado no servidor Ubuntu. A validação local com Bash deve ser executada conforme descrito acima antes de aplicar.
