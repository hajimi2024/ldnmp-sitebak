#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import fcntl, os, pty, re, select, struct, subprocess, termios, time, unicodedata

def run(script, width, locale='C.UTF-8'):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 30, width, 0, 0))
    # Deliberately stale COLUMNS. The actual PTY width takes priority.
    proc = subprocess.Popen(['bash', '-c', 'source ./sitebak.sh; ' + script],
                            stdin=subprocess.DEVNULL, stdout=slave, stderr=slave,
                            env=dict(os.environ, TERM='xterm', LC_ALL=locale, COLUMNS='160'))
    os.close(slave)
    data = bytearray()
    deadline = time.monotonic() + 15
    try:
        while select.select([master], [], [], max(0, deadline - time.monotonic()))[0]:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break
            if not chunk:
                break
            data.extend(chunk)
        else:
            raise AssertionError("PTY did not close")
        assert proc.wait(timeout=2) == 0, data
    finally:
        os.close(master)
        if proc.poll() is None:
            proc.kill()
            proc.wait()
    raw = re.sub(r'\x1b\[[0-9;]*m', '', data.decode()).replace('\r\n', '\n')
    visible = []
    for line in raw.split('\n'):
        frames = line.split('\r\x1b[2K')
        for frame in frames[1:]:
            if '阶段' in frame:
                assert sum(2 if unicodedata.east_asian_width(c) in 'WF' else 1
                           for c in frame) < width, (width, frame)
        visible.append(frames[-1])
    return raw, '\n'.join(visible)

script = '''
migration_stage_begin 验证
migration_empty_site_ok firstmart.com.au
migration_stage_complete 目标站点与空数据库验证完成
migration_stage_begin 检查备份
migration_stage_status 正在检查备份包：demo1.momo301.shop_20261227_195142.tar.gz
migration_stage_status 正在检查并解压外层备份包，大文件可能需要数分钟，请耐心等待。
migration_stage_complete 备份包检查完成：demo1.momo301.shop_20261227_195142.tar.gz
for stage in {3..6}; do migration_stage_begin 检查; migration_stage_complete 完成; done
migration_stage_begin 文件替换
migration_checkpoint 75 正在进行导入后校验
warn 测试警告
migration_stage_complete 文件导入完成
migration_stage_begin 收尾
migration_progress_set 20 '正在替换旧域名：demo1.momo301.shop → firstmart.com.au'
migration_stage_complete 站点配置与目标网址校验完成
[[ -z "$MIGRATION_TICK_PID" ]]
'''
for width in (50, 80, 100, 120, 160):
    raw, screen = run(script, width)
    assert re.findall(r'(\d+|--)% 阶段(\d)/8', screen) == [
        ('100', str(i)) for i in range(1, 9)], screen
    assert '测试警告' in screen and 'firstmart.com.au' in screen
    assert 'firstmart.c\n' not in screen
raw, screen = run('''
migration_stage_begin 检查
migration_progress_set 25 正在等待
sleep 2.3
err 测试错误
migration_progress_end
[[ -z "$MIGRATION_TICK_PID" ]]
''', 80)
dots = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
frames = re.findall(r'等待 ([' + dots + r']) (\d+)s', raw)
assert ''.join(c for c, t in frames).startswith(dots + dots[0]), raw
assert len(set(t for c, t in frames)) >= 2, frames
assert not set(dots).intersection(screen), screen
assert '测试错误' in screen and '阶段1/8 未完成' in screen and '100%' not in raw, screen
for locale, cycle in [('C', '|/-\\'), ('C.UTF-8', dots)]:
    raw, screen = run('migration_stage_begin 检查; sleep 1.6; migration_stage_complete 完成', 50, locale)
    animation = ''.join(re.findall(r'检查 (.) \d+s', raw))
    assert animation.startswith(cycle), (locale, raw)
    assert re.search(r'100% 阶段1/8：完成 \d+s', screen), screen
    assert not set(dots).intersection(screen), screen
for mode, domain in [('change-domain', 'new.example'), ('keep-domain', 'old.example'), ('keep-auto', 'auto.example')]:
    for width in (40, 100):
        raw, screen = run(f'COLUMNS={width} bash tests/migration-import.sh --pty {mode}', width)
        final = screen.rsplit('\x1b[3J', 1)[-1]
        rows = final.splitlines()
        stages = [i for i, row in enumerate(rows) if re.search(r'阶段\d/8', row)]
        assert len(stages) == 8 and stages[-1] - stages[0] == 7, final
        for n, i in enumerate(stages, 1):
            assert re.search(fr'100% 阶段{n}/8.* \d+s$', rows[i]), final
        assert f'WordPress 前台：http://{domain}\nWordPress 后台：http://{domain}/wp-admin\n' in final, final
        rules = [line for line in re.findall(r'^-+$', final, re.M) if len(line) != 38]  # banner
        long_rule = '-' * min(51, width - 1)
        assert rules.count(long_rule) >= 3 and rules[-1] == '-' * 14, final
        assert rules.count('-' * 14) == final.count('0.  返回上一级'), final
        assert set(rules) == {long_rule, '-' * 14}, final
        assert final.count(long_rule + '\n\n0.  返回上一级\n\n' + '-' * 14 + '\n') == rules.count('-' * 14), final
print('PASS: PTY widths, eight final rows, heartbeat, warning and failure cleanup')
PY
