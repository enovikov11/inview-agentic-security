# 2-2. Mount namespace: копия дерева и pivot_root

> Mount namespace начинается с копии всего дерева: изолировано только то, что явно поменяли.

- Внутри видно всё то же; tmpfs поверх секрета и ro bind действуют только в этом namespace.
- `chroot` меняет корень поиска путей одного процесса, старое дерево остаётся — «root» userns выходит.
- `pivot_root` + `umount -l` старого корня: в namespace нет пути к `/home`, есть только смонтированное явно.
- Унаследованные открытые fd `pivot_root` не закрывает — их закрывает сама песочница.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-private-mounts.sh`](1-private-mounts.sh) | guest → sandbox (`unshare -r --mount`) | mount-ов столько же (`28` = `28`) · `shared` → `private` · секретов под tmpfs `0` · `Read-only file system` |
| [`./2-chroot-escape.sh`](2-chroot-escape.sh) | guest → sandbox (`unshare -r`) | `ls / = []` → `['bin', 'dev', 'etc', 'home', …]` · секрет `виден: True` |
| [`./3-pivot-root.sh`](3-pivot-root.sh) | guest → sandbox (`unshare -r --mount --pid`) | `ls / : nix proc tmp work` · секрет: `No such file` · тот же побег: `виден: False` |

**Вывод:** гарантирует свой вид дерева (изменения не уходят наружу), после `pivot_root` старого корня нет;
не гарантирует скрытия по умолчанию (это копия) и закрытия унаследованных fd; `chroot` — не граница.
