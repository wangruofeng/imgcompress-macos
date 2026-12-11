#!/usr/bin/env python3
"""顺序执行，避免原生与 WASM 争抢 CPU。保留原始数据，不预设性能倍数。"""
import argparse
import datetime
import hashlib
import json
import platform
import statistics
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

def run_json(args):
    start = time.perf_counter()
    completed = subprocess.run([str(x) for x in args], cwd=ROOT, check=True, capture_output=True, text=True)
    return json.loads(completed.stdout), (time.perf_counter() - start) * 1000

def write_report(report, output):
    local_time = datetime.datetime.fromisoformat(report['timestamp']).astimezone(datetime.timezone(datetime.timedelta(hours=8))).isoformat()
    lines = ['# 性能基线（第一阶段）', '',
        f"执行时间（北京时间）：{local_time}；机器：{report['machine']}；系统：{report['os']}。", '',
        '## 编码器对照', '', report['scope'], '',
        '| 合成样本 | 尺寸 | 原生中位数 ms | WASM 中位数 ms | 提速比 | 原生 / WASM 峰值 RSS MiB | 输出字节一致 |',
        '| --- | --- | ---: | ---: | ---: | ---: | --- |']
    for item in report['encoding']:
        a, b = item['native'], item['legacyWasm']
        lines.append(f"| {item['fixture']} | {a['width']} × {a['height']} | {statistics.median(a['samplesMilliseconds']):.2f} | {statistics.median(b['samplesMilliseconds']):.2f} | {item['speedup']:.2f}× | {a['peakRSSBytes']/2**20:.1f} / {b['peakRSSBytes']/2**20:.1f} | {'是' if item['sameOutputBytes'] else '否'} |")
    lines += ['', 'RSS 是各自测试进程的峰值，包含运行时、输入载入、预热和编码；不是编码器净分配量，也不是完整旧版 App 内存。样本均为确定性合成图片，尚未覆盖真实照片、全部格式与多台机器。', '',
        '## 原生端到端与缓存', '',
        '每个场景执行一次。核心时间包含快照、摘要、调度、编解码或缓存校验、缓存写入和结果导出；进程时间另含启动与退出。缩小输出与原尺寸输出不是相同工作量，不据此宣称同任务提速。', '',
        '| 样本 | 最大宽度（0 为原尺寸） | 场景 | 核心 ms | 进程 ms | 路径 |',
        '| --- | ---: | --- | ---: | ---: | --- |']
    for item in report['pipeline']:
        result = item['result']
        lines.append(f"| {item['fixture']} | {item['maxWidth']} | {item['scenario']} | {result['elapsedMilliseconds']:.2f} | {item['processWallMilliseconds']:.2f} | {result['route']} |")
    batch = report['duplicateBatch']
    if batch:
        lines += ['', '## 重复批次', '', f"24 份相同输入，4 路配置；进程总耗时 {batch['processWallMilliseconds']:.2f} ms。路径计数：`{json.dumps(batch['routes'], ensure_ascii=False)}`。", '',
            '这衡量去重，不衡量 24 张不同图片的编码吞吐。内容校验和每个输出文件的导出均真实执行。']
    lines += ['', '## 结论与下一步', '',
        '本次没有证明首次编码快 100 倍或 1000 倍。编码器提速、缓存收益与批量去重需分别解读。下一步扩充真实照片/截图、逐阶段剖析、原版 WebView 端到端及不同机器测试，再决定进一步优化和 GUI 开发。', '',
        '复现：先运行 `scripts/bootstrap-webp.sh`、`scripts/swift.sh build -c release`，再运行 `python3 scripts/benchmark.py --legacy /path/to/original/imgcompress`。完整样本与次数见同名 JSON。', '']
    output.with_suffix('.md').write_text('\n'.join(lines))

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--legacy', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=ROOT / 'benchmarks/latest.json')
    args = parser.parse_args()
    exe = ROOT / '.build/release/compression-bench'
    work = ROOT / 'benchmarks/work' / datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    work.mkdir(parents=True)
    run_json([exe, 'generate', work])
    report = {'schema': 1, 'machine': platform.machine(), 'os': platform.platform(),
              'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'scope': '编码基线：相同 RGBA，quality=80/method=4/thread_level=0，一次预热、三次测量，均包含输出写入；WASM 在 Node 中运行，不代表旧版 WebView 端到端。',
              'encoding': [], 'pipeline': [], 'duplicateBatch': {}}
    for name, width, height in [('gradient', 1600, 1000), ('alpha', 1200, 800), ('large', 4000, 3000)]:
        raw = work / (name + '.rgba')
        native_file, wasm_file = work / (name + '-native.webp'), work / (name + '-wasm.webp')
        native, _ = run_json([exe, 'encode-rgba', raw, width, height, native_file, 3])
        wasm, _ = run_json(['node', ROOT / 'scripts/wasm-baseline.mjs', args.legacy, raw, width, height, wasm_file, 3])
        comparison, _ = run_json([exe, 'compare', native_file, wasm_file])
        same_bytes = hashlib.sha256(native_file.read_bytes()).digest() == hashlib.sha256(wasm_file.read_bytes()).digest()
        report['encoding'].append({'fixture': name, 'native': native, 'legacyWasm': wasm,
            'speedup': statistics.median(wasm['samplesMilliseconds']) / statistics.median(native['samplesMilliseconds']),
            'sameOutputBytes': same_bytes, 'decodedComparison': comparison})
        for max_width in [0, 800]:
            cache = work / f'engine-{name}-{max_width}'
            for route in ['cold', 'cached']:
                result, process_ms = run_json([exe, 'compress', work / (name + '.png'),
                    work / f'{name}-{max_width}-{route}.webp', 'webp', max_width, cache])
                report['pipeline'].append({'fixture': name, 'maxWidth': max_width,
                    'scenario': route, 'result': result, 'processWallMilliseconds': process_ms})
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    batch, wall = run_json([exe, 'batch', work / 'gradient.png', work / 'batch', 24, 4])
    report['duplicateBatch'] = {'count': 24, 'processWallMilliseconds': wall,
        'routes': {route: sum(x['route'] == route for x in batch) for route in ['encoded', 'cacheHit', 'coalesced']},
        'results': batch}
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    write_report(report, args.output)
    print(args.output)

if __name__ == '__main__':
    main()
