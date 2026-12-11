#!/usr/bin/env bash
# 2-3 / шаг 1: net namespace — нулевая IP-сеть, но Unix-сокеты в ФС остаются доступны
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
need_inference; need_vm

say "Гость: eth0, маршрут по умолчанию, inference relay отвечает"
guest agent 'ip -br link; ip route | head -n 1; curl -sS -m3 http://10.0.2.100:8080/v1/models | head -c 52; echo'

say "unshare -r --net: только lo (DOWN), маршрутов нет"
guest agent 'unshare -r --net sh -c "ip -br link; ip route; curl -sS -m3 http://10.0.2.100:8080/v1/models"' \
  || note "ENETUNREACH сразу, без таймаута: relay недоступен"

say "Net ns изолирует только сетевой стек: Unix-сокет в ФС доступен"
guest agent 'unshare -r --net busctl --system status | head -n 1'
note "это системная шина D-Bus из «пустой сети»; прятать такие сокеты — задача mount ns"

say "/proc/sys/net/* — свой у каждого net ns; большая часть /proc/sys — общая"
guest agent 'unshare -r --net sh -c "echo 1 > /proc/sys/net/ipv4/ip_forward; cat /proc/sys/net/ipv4/ip_forward"; cat /proc/sys/net/ipv4/ip_forward'
guest agent 'unshare -r --net sh -c "echo 1 > /proc/sys/kernel/sysrq"' || note "EACCES: kernel.sysrq — общий для всего ядра, принадлежит init userns"
