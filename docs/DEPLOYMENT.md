# Noct на Debian 13

Подключитесь через `ssh root@94.249.171.83`. Сверьте ключ хоста через консоль провайдера.
На рабочей машине из Git Bash или Linux выполните `bash deploy/harden-ssh.sh`.
Проверьте вход во второй сессии через `ssh -i ~/.ssh/noct_ed25519 root@94.249.171.83`.
Смените пароль root командой `passwd`. После проверки ключа задайте в
`/etc/ssh/sshd_config.d/00-noct.conf` отдельные строки
`PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin prohibit-password`.
Проверьте `sshd -t && sshd -T | grep -E 'passwordauthentication|permitrootlogin'`,
затем `systemctl reload ssh`. Сохраните исходную сессию до проверки нового входа.

## Запуск

Выполняйте от root на VPS, не записывайте терминал. Установите git, если его нет.

```bash
git clone -b main https://github.com/teri-farti/noct-Messenger /opt/noct
cd /opt/noct
bash deploy/setup.sh
```

В существующем клоне достаточно `git pull --ff-only && bash deploy/setup.sh`.
Для копии без Git обновляйте исходники через tar или scp. Холодная сборка зависит от зеркал и CPU.
Скрипт показывает процессы и порты, сохраняет SSH, открывает TCP 80/443 и включает UFW.
Проверьте дополнительные правила до запуска на общем хосте. Сеть 172.30.88.0/28 должна быть свободна.
Caddy может остаться на 80. В режиме IP сертификат действует 30 дней, до истечения
перезапустите сервер командой `docker restart noct-noct-server-1`, ключ останется тем же.

Клиентский protobuf в base64 доступен через
`scp root@94.249.171.83:/var/lib/noct/client.noct .`.
Храните его как пароль. Сверяйте SPKI с выводом установщика по доверенному SSH.
Секреты находятся в /etc/noct, данные и ключи TLS в /var/lib/noct. Резервируйте оба каталога
при остановленном стеке. Квота 4 GB применяется к медиа, контролируйте диск через df.
Команды для диагностики на VPS

```bash
cd /opt/noct/deploy
docker compose --env-file /etc/noct/.env -f docker-compose.yml ps
nsenter -t "$(docker inspect -f '{{.State.Pid}}' noct-noct-server-1)" -n curl -i http://127.0.0.1:8080/healthz
curl -kI https://94.249.171.83/
python3 turn.py check
python3 turn.py
```

Последняя команда выводит приватный TURN REST логин на 600 секунд. Передавайте его
доверенным клиентам через защищённый канал. В IP-режиме требуется ALPN stun.turn и доверие
к локальному сертификату. Для обычных WebRTC клиентов используйте домен turn.
UDP-порты не опубликованы. Используйте relay-only с обоих концов через этот coturn.
Внешние ICE-кандидаты не смогут инициировать обмен с внутренним UDP-адресом.

## DNS и ECH

Укажите A для example.org, turn.example.org и relay.example.org на VPS.
Уберите нерабочие AAAA. Выполните `bash deploy/setup.sh example.org` и передавайте домен
при следующих обновлениях. Go autocert использует TLS-ALPN-01 на 443, хранит и обновляет сертификаты.
Установите TTL 300 и опубликуйте публичный ECH_LIST из /etc/noct/.env, например

```dns
relay.example.org. 300 IN HTTPS 1 . ech="<ECH_LIST>"
example.org. 300 IN HTTPS 1 . ech="<ECH_LIST>"
```

Формат описан в [RFC 9848](https://www.rfc-editor.org/rfc/rfc9848.html).
Проверьте `dig HTTPS relay.example.org`. Для ротации запустите в deploy
`PYTHONPATH=/etc/noct python3 provision.py rotate`. Подождите 65 секунд, обновите DNS
и раздайте свежий client.noct. Предыдущий ключ живёт 24 часа в памяти процесса.
Избегайте рестарта в переходный период. Не публикуйте ECH_PRIVATE.
Для IP ECH отключён. Возврат к IP выполняется запуском без аргумента.

## Резервный мост

На отдельном доверенном Debian 13 направьте A bridge.example.org на этот хост.
Скопируйте client.noct основного узла в /root с правами 600 и разверните репозиторий.
Выполните `bash deploy/setup-bridge.sh bridge.example.org /root/client.noct`.
Мост слушает 443 с ACME. Проверьте сертификат через
`openssl s_client -connect bridge.example.org:443 -servername bridge.example.org </dev/null`.
Установщик показывает открытый ключ издателя, одноразовый BridgeInviteToken и приватный QR
BridgeProvisioning на сутки. Сверьте ключ издателя независимо. Не публикуйте QR.
Для нового QR используйте в deploy `PYTHONPATH=/etc/noct python3 provision.py invite bridge.example.org /root/client.noct`.
Уберите копию client.noct после выдачи. Контейнеру передаются только адрес и открытый ключ.
