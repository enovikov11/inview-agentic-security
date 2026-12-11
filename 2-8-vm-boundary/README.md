# 2-8. VM: граница переезжает на виртуальное железо

> Контейнер делит ядро хоста; VM запускает своё ядро, и граница — это KVM плюс устройства, которые эмулирует QEMU.

- QEMU — обычный процесс контейнера: права root контейнера + `/dev/kvm`; побег гость → QEMU = root контейнера
- Ядро гостя — та же сборка, что у хоста (uname одинаков), но другой экземпляр: свой `boot_id`, cmdline, uptime
- Каждый проброс (каталог, GPU, сокет, порт) — дыра по дизайну; у нас: slirp `restrict=on`, SSH-hostfwd, один guestfwd
- Свежий гость = новый overlay + заново упакованный образ /nix/store ([guest.nix](../_meta/nix/guest.nix)): следы стёрты

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-fresh-boot.sh`](1-fresh-boot.sh) | контейнер → guest | `fresh disk: yes`, `QEMU start -> SSH: ~11s`; `~/runs`: No such file |
| [`./2-qemu-process.sh`](2-qemu-process.sh) | контейнер | `CapEff` = контейнера; `restrict=on`, 1 hostfwd + 1 guestfwd; 9p/vfio: 0 |
| [`./3-two-kernels.sh`](3-two-kernels.sh) | контейнер vs guest | `/proc/version` одинаков, `boot_id` разный, `hypervisor-флаг у 8` |
| [`./4-virtual-hardware.sh`](4-virtual-hardware.sh) | guest (root) | `kvm`, virtio net/blk/rng; 9p/virtiofs: 0, GPU: 0, `/work`: нет |

**Вывод:** гарантирует отдельное ядро — root, модули и netns гостя не достают до ядра хоста, сеть режется снаружи гостя;
не гарантирует защиту от багов KVM/QEMU и безопасность того, что вы сами пробросили в VM.
