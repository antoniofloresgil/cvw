# Remote checkpoint boot on the Nexys Video

On 2026-12-01, the Nexys Video resumed checkpoint 47 of `727.cppcheck_r`
(mode A) from its installed microSD. It printed `@@SPEC-CMD 1 rc=0` and
returned to a BusyBox shell. The board-generated `hello_bogey.txt` had
MD5 `1112c2b529893cd6604b8b8a84e691be`, matching the archived output from
the previous board run.

The host checkout was `main` at `14d8e2070cf2f86395e525b6a839cead82b7e3bb`.
The existing `fpganexysvideo` bitstream was built from
`838d098ddb1d9c959f3e47e0de9ec1eea5c591cf` with Vivado 2024.2,
`NHARTS=1`, `NO_ILA=1`, and `SYSTEMCLOCK=20000000`. Its SHA-256 was
`b0dc3f747c301960b8442aee536dca093cae02d6561abf56a42db0cc1fa2ab59`.
The unchanged `cppcheck-47.img` had SHA-256
`22db3b080c46bb9c31a0d84dcd152dcb0d09908d96e1144ca55bec01445329a0`.

The already-running board Linux received the compressed image over UART into
tmpfs. The regular console transfer suffered RX overruns. A temporary
polled receiver at 250 kbaud with checksummed frames and retries transferred
10,189,996 bytes in 1,396 s. The SHA-256 computed in the board's shell
matched the host's after the UART returned to 115200 baud.

On `/dev/mmcblk0`, the stage script verified the original GPT and unmounted
`/mnt/d` before writing the image at LBA 1,048,576, past all existing
partitions. A full readback matched the image's POSIX `cksum` of 2375916611
and size of 268,472,832 bytes. The new primary and secondary GPTs were read
back and checked with SHA-256. Entries 1–3 now point to the relocated
checkpoint payload. The original boot entries became 5–7, and the original
data partition remained entry 4. The image and GPT writes stayed outside
all four original partition ranges. The original GPT sectors were saved
before the change.

`openFPGALoader -b nexysVideo -m <fpgaTop.bit>` (v0.13.1) reported
`isc_done 1` and `done 1`. The ZSBL loaded 524,288 sectors into DDR3 and
jumped at 466.63936 s. The next benchmark status on the UART was
`@@SPEC-CMD 1 rc=0`. The checkpoint GPT remains active on the card.

Local artifacts are in `/datos/cvw-artifacts/ckpt-cppcheck47-board-20261201/`.
`boot-uart.log`, `program.log`, `board-card-update.sh`, the UART transfer
logs and the backed-up GPTs record the steps and results. `SHA256SUMS`
identifies the captured boot evidence and GPTs. This result covers the
retained single-hart 20 MHz bitstream and checkpoint 47.

## Check after the PC shutdown (2026-12-02)

The PC shut down on the afternoon of 2026-12-01 (cause undetermined) and
the board came back showing the Digilent demo. On 2026-12-02 the same
bitstream (SHA-256 `b0dc3f74…`) was loaded again with
`openFPGALoader -b nexysVideo -m` (`isc_done 1`, `done 1`). The ZSBL
initialized the microSD, read the GPT, loaded the device tree, OpenSBI and
the kernel, and jumped at 466.6 s, as on 2026-12-01 (466.64 s). The UART
then printed `@@SPEC-CMD 1 rc=0`, and Linux reached the login prompt with
BusyBox running. The card and the checkpoint GPT are intact. The MD5 of
`hello_bogey.txt` was not rechecked (the login timed out after 60 s).

The board holds the bitstream only until it is powered off or
reconfigured. Evidence: `boot-uart-20261202.log` (SHA-256 `85cd8e86…`) and
`program-20261202.log` in `/datos/cvw-artifacts/recovery-20261202/`.
