#!/usr/bin/env python3
"""Apply hotspot-opt-v2 (20261204) to vllm shm_broadcast.py acquire_read:
inline the per-iteration Python calls identified by the case35
(contiguous_elementwise_slp) PC reverse mapping — the spin loop's cost is
dominated by the CPython CALL machinery (frame push/pop, arg handling,
Py_DECREF of temporaries), so:

  1. hoist loop invariants (flag index, spin condition) once per block
  2. inline check()'s body (fence + flag reads) — no per-iteration call
     (the closure is kept for the optional SPINLOOP_EXT path)
  3. inline wait()'s busy path (monotonic compare + sched_yield) — zero
     Python calls while spinning; idle path keeps wait()/timeout semantics
  4. busy path skips the shutting_down/should_warn checks (they run on the
     idle path; logging-only behavioural difference, see report)

Idempotent-guarded: every pattern must match exactly once.
"""
import io, sys

SB = '/usr/local/lib/python3.12/site-packages/vllm/distributed/device_communicators/shm_broadcast.py'

def patch(path, replacements):
    src = io.open(path, encoding='utf-8').read()
    for old, new in replacements:
        n = src.count(old)
        assert n == 1, '%s: pattern count=%d (expect 1):\n%r' % (path, n, old[:160])
        src = src.replace(old, new)
    io.open(path, 'w', encoding='utf-8').write(src)
    print('patched %s (%d replacements)' % (path, len(replacements)))

patches = [
    # 1. hoist loop invariants (flag index + spin condition) before the loop
    (
        """                return not (not written_flag or read_flag)

            while True:
                if SPINLOOP_EXT_ENABLED and not check():""",
        """                return not (not written_flag or read_flag)

            # [hotspot-opt-v2 20261204] loop invariants hoisted once per block.
            flag_idx = self.local_reader_rank + 1
            spin = self._spin_condition

            while True:
                if SPINLOOP_EXT_ENABLED and not check():""",
    ),
    # 2. inline check() body: fence + flag reads, no per-iteration call
    (
        """                if not check():
                    # this block is either
                    # (1) not written
                    # (2) already read by this reader""",
        """                # [hotspot-opt-v2 20261204] check() body inlined: fence +
                # flag reads with no per-iteration Python function call
                # (case35 trace: the CALL machinery itself was the dominant
                # cost of the spin loop).
                _fence_acquire()
                _fence_release()
                read_flag = metadata_buffer[flag_idx]
                written_flag = metadata_buffer[0]
                if read_flag or not written_flag:
                    # this block is either
                    # (1) not written
                    # (2) already read by this reader""",
    ),
    # 3. inline wait()'s busy path; idle path keeps original semantics
    (
        """                    # [hotspot-opt 20261202] pass the timeout object; wait()
                    # computes timeout_ms lazily (only on the idle path).
                    self._spin_condition.wait(read_timeout=read_timeout)""",
        """                    # [hotspot-opt-v2 20261204] busy path of wait() inlined:
                    # inside the busy window we only yield — zero Python
                    # calls per spin. The idle path (busy window expired)
                    # keeps the original wait()/timeout/shutdown/warn
                    # semantics; the busy path defers the shutdown/warn
                    # checks to the idle transition (logging-only diff).
                    if time.monotonic() <= spin.last_read + spin.busy_loop_s:
                        sched_yield()
                        continue
                    spin.wait(read_timeout=read_timeout)""",
    ),
    # 4. ready path: hoisted flag index + inline fence + hoisted spin ref
    (
        """                # caller has read from the buffer
                # set the read flag
                metadata_buffer[self.local_reader_rank + 1] = 1
                # Memory fence ensures the read flag is visible to the writer.
                # Without this, writer may not see our read completion and
                # could wait indefinitely for all readers to finish.
                memory_fence()
                self.current_idx = (self.current_idx + 1) % self.buffer.max_chunks

                self._spin_condition.record_read()
                break""",
        """                # caller has read from the buffer
                # set the read flag
                metadata_buffer[flag_idx] = 1
                # Memory fence ensures the read flag is visible to the writer.
                # Without this, writer may not see our read completion and
                # could wait indefinitely for all readers to finish.
                # [hotspot-opt-v2 20261204] inline memory_fence call.
                _fence_acquire()
                _fence_release()
                self.current_idx = (self.current_idx + 1) % self.buffer.max_chunks

                spin.record_read()
                break""",
    ),
]

patch(SB, patches)
print('ALL V2 PATCHES APPLIED')
