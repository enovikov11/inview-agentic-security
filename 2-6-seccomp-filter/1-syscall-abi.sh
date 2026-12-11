#!/usr/bin/env bash
# 2-6 / шаг 1: syscall ABI — что программа на самом деле просит у ядра (номер вызова + числа в регистрах)
# timeout: 90   (замер 0 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm

say "curl к inference: какие socket()/connect() он делает"
guest agent 'strace -f -e trace=socket,connect curl -s -o /dev/null http://10.0.2.100:8080/v1/models 2>&1 \
  | grep -E "nscd|AF_INET, |inet_addr" | uniq'
note "сначала AF_UNIX к локальному демону nscd, потом TCP к 10.0.2.100:8080"

say "Как это видит ядро (и seccomp): номер syscall и сырые числа"
guest agent "strace -X raw -e trace=socket python3 -c 'import socket; socket.socket()' 2>&1 | grep '^socket'"
guest agent 'scmp_sys_resolver socket'
note "socket = syscall 41, AF_INET = 2; адрес у connect() — указатель на память, фильтр его не читает"
