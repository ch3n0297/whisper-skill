#!/usr/bin/env python3
"""Offline transcription with official OpenAI Whisper weights and implementation."""
from pathlib import Path
from collections import Counter
import argparse
import hashlib
import importlib.metadata
import json
import math
import re
import subprocess
import time


def write_json(path, value):
    temp = path.with_suffix(path.suffix + '.tmp')
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')
    temp.replace(path)


def stamp(seconds, separator='.'):
    ms = round(seconds * 1000)
    return f'{ms//3600000:02}:{ms//60000%60:02}:{ms//1000%60:02}{separator}{ms%1000:03}'


def sha256(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(8 * 1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path)
    parser.add_argument('--out-dir', required=True, type=Path)
    parser.add_argument('--model-path', type=Path, default=Path.home() / '.cache/whisper/large-v3.pt')
    parser.add_argument('--device', choices=['auto', 'cpu', 'mps'], default='auto')
    parser.add_argument('--chunk-seconds', type=int, default=120)
    parser.add_argument('--duration', type=float, help='Optional first-N-seconds functional test')
    args = parser.parse_args()
    if args.chunk_seconds <= 0 or (args.duration is not None and args.duration <= 0):
        parser.error('Durations must be positive')
    if not args.input.is_file() or not args.model_path.is_file():
        parser.error('Input and local model must exist; this tool does not download or upload anything')

    import torch
    import whisper

    device = ('mps' if torch.backends.mps.is_available() else 'cpu') if args.device == 'auto' else args.device
    if device == 'mps' and not torch.backends.mps.is_available():
        parser.error('MPS is unavailable; select CPU explicitly or investigate the runtime')
    out = args.out_dir.resolve()
    out.mkdir(parents=True, exist_ok=True)
    source = args.input.resolve()
    probe = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'json', str(source)], text=True))
    duration = float(probe['format']['duration'])
    if args.duration is not None:
        duration = min(duration, args.duration)
    expected = whisper._MODELS['large-v3'].split('/')[-2]
    model_digest = sha256(args.model_path)
    if model_digest != expected:
        parser.error('Model is not the official unmodified OpenAI large-v3 checkpoint')
    request = {'backend': 'openai-whisper-local', 'model': 'large-v3', 'model_sha256': model_digest,
               'input_file': str(source), 'source_sha256': sha256(source), 'duration_seconds': duration,
               'device': device, 'chunk_seconds': args.chunk_seconds, 'language': None, 'prompt': None,
               'task': 'transcribe', 'condition_on_previous_text': False, 'beam_size': 5,
               'fp16': device == 'mps', 'api_requests_sent': 0,
               'versions': {name: importlib.metadata.version(name) for name in ['openai-whisper', 'torch', 'numpy']}}
    if (out / 'request.json').exists():
        if json.loads((out / 'request.json').read_text()) != request:
            parser.error('Output directory belongs to different input/options; use another directory')
    write_json(out / 'request.json', request)
    audio_path = out / 'audio.wav'
    if not audio_path.exists():
        temporary = out / 'audio.tmp.wav'
        subprocess.run(['ffmpeg', '-v', 'error', '-nostdin', '-y', '-i', str(source), '-t', str(duration), '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', str(temporary)], check=True)
        temporary.replace(audio_path)
    audio = whisper.load_audio(str(audio_path))
    duration = min(duration, len(audio) / 16000)
    total = math.ceil(duration / args.chunk_seconds)
    print(f'LOADING official large-v3 on {device}; {duration:.2f}s audio; {total} local chunks', flush=True)
    before = time.monotonic()
    model = whisper.load_model(str(args.model_path), device='cpu')
    if device == 'mps':
        # Alignment heads are a small boolean metadata buffer, not learned weights.
        # MPS cannot move sparse buffers; retain the same values in dense layout.
        model.alignment_heads = model.alignment_heads.to_dense()
        model = model.to('mps')
    print(f'MODEL_READY in {time.monotonic()-before:.1f}s', flush=True)
    chunks, segments, raw_text, audit = [], [], [], []
    for i in range(total):
        start, end = i * args.chunk_seconds, min((i+1) * args.chunk_seconds, duration)
        target = out / 'chunks' / f'part_{i+1:03d}'
        target.mkdir(parents=True, exist_ok=True)
        progress = {'status': 'running', 'completed': i, 'total': total, 'current_start': start, 'current_end': end}
        write_json(out / 'progress.json', progress)
        result_path = target / 'response.json'
        if result_path.exists():
            result = json.loads(result_path.read_text())
            print(f'RESUME {i+1}/{total}', flush=True)
        else:
            print(f'START {i+1}/{total} [{stamp(start)}-{stamp(end)}]', flush=True)
            tick = time.monotonic()
            with torch.inference_mode():
                result = model.transcribe(audio[round(start*16000):round(end*16000)],
                    task='transcribe', language=None, initial_prompt=None, verbose=False,
                    fp16=device == 'mps', beam_size=5, best_of=5, condition_on_previous_text=False,
                    word_timestamps=False)
            write_json(result_path, result)
            (target / 'transcript.txt').write_text(result['text'] + '\n')
            print(f'DONE {i+1}/{total} in {time.monotonic()-tick:.1f}s; {len(result["text"])} chars; {result["language"]}', flush=True)
        normalized = [re.sub(r'\W+', '', s['text']).strip() for s in result['segments']]
        repeated = {text: count for text, count in Counter(normalized).items() if text and count >= 4}
        uncertain = [s['id'] for s in result['segments'] if s.get('avg_logprob', 0) < -1 or s.get('compression_ratio', 0) > 2.4]
        bounds = []
        for s in result['segments']:
            if s['start'] < 0 or s['end'] > end-start+0.05 or s['end'] < s['start']:
                bounds.append(s['id'])
            segments.append({**s, 'source_part': i+1, 'start': start+s['start'], 'end': start+s['end']})
        chunks.append({'part': i+1, 'start': start, 'end': end, 'run_dir': str(target), 'language': result['language'], 'characters': len(result['text'])})
        raw_text.extend([f'第 {i+1} 段 [{stamp(start)} 至 {stamp(end)}]', result['text'], ''])
        audit.append({'part': i+1, 'language': result['language'], 'segments': len(result['segments']), 'repeated_phrases': repeated, 'low_confidence_segment_ids': uncertain, 'out_of_range_segment_ids': bounds})
        write_json(out / 'manifest.json', {'source': str(source), 'duration': duration, 'chunks': chunks})
        write_json(out / 'quality_audit.json', audit)
        (out / 'transcript.txt').write_text('\n'.join(raw_text))
        if device == 'mps':
            torch.mps.empty_cache()
    write_json(out / 'response.json', {'text': '\n'.join(raw_text), 'segments': segments, 'duration': duration})
    timed = ['自動轉錄原始時間戳；時間以原影片起點計算。', '']
    for s in segments:
        timed.append(f'[{stamp(s["start"])}–{stamp(s["end"])}] {s["text"].strip()}')
    (out / 'segments.txt').write_text('\n'.join(timed)+'\n')
    write_json(out / 'progress.json', {'status': 'complete', 'completed': total, 'total': total, 'elapsed_seconds': time.monotonic()-before})
    print(f'COMPLETE {total} chunks; {time.monotonic()-before:.1f}s including model load', flush=True)


if __name__ == '__main__':
    main()
