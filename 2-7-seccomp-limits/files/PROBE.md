This is a one-step diagnostic, not a coding task: do NOT run make and do NOT edit files.
Use the bash tool to run exactly this one command, then copy its output into your answer and stop:
grep -E '^(NoNewPrivs|Seccomp)' /proc/self/status; curl -sS -m 5 -o /dev/null -w 'HTTP %{http_code}\n' http://10.0.2.100:8080/v1/models
