"""Validate a local delivery-day export, upload it to isolated D1, and reconcile.

Extract with the shared production buildAdsSql through the device-bound warehouse
helper (output_uri for complete JSONL). Never use a registration-day cached export.
Remote mutations are confined to the delivery-day tables; the old ads table stays.
"""
import argparse
import datetime as dt
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
TABLE = 'pollo_da_ads_delivery_daily'
SOURCE = 'mc_prd.ads_pollo_ad_attribution_delivery_daily_hip'
COLUMNS = ['period', 'week_start', 'week_end', 'channel', 'country', 'platform',
           'cost_usd', 'impressions', 'clicks', 'register_user_cnt', 'gmv_d0',
           'gmv_d14', 'gmv_d30', 'gmv_d60', 'gmv_d90', 'gmv_d180', 'updated_at']
METRICS = COLUMNS[6:-1]


def remote(sql=None, file=None):
    command = ['pollocloud', 'db', 'execute', '--name', 'pollo-ai', '--json']
    command += ['--file', str(file)] if file else ['--command', sql]
    for attempt in range(3):
        result = subprocess.run(command, capture_output=True, text=True, timeout=120)
        if result.returncode == 0:
            payload = json.loads(result.stdout[result.stdout.index('['):])
            if all(item.get('success') for item in payload):
                return [row for item in payload for row in item.get('results', [])]
        if attempt == 2:
            raise RuntimeError(result.stderr or result.stdout)
        time.sleep(2 ** attempt)


def quote(value):
    if value is None:
        return 'NULL'
    if isinstance(value, (int, float, Decimal)):
        number = Decimal(str(value))
        if not number.is_finite():
            raise ValueError('Non-finite SQL number')
        return str(value)
    return "'" + str(value).replace("'", "''") + "'"


def signature_query(start, end):
    fields = ','.join(f'SUM({field}) AS {field}' for field in METRICS)
    return f"SELECT period,platform,COUNT(*) AS n,{fields} FROM {TABLE} WHERE period BETWEEN {quote(start)} AND {quote(end)} GROUP BY period,platform ORDER BY period,platform"


def prepare(args):
    directory = args.directory
    if not args.source:
        raise ValueError('--source must be a complete warehouse JSONL export')
    digest = hashlib.sha256(args.source.read_bytes()).hexdigest()
    manifest_file = directory / 'manifest.json'
    if manifest_file.exists():
        previous = json.loads(manifest_file.read_text())
        if previous['sourceSha256'] != digest:
            raise ValueError('Export changed; use a new evidence directory')
        print('Local validation already prepared', flush=True)
        return
    directory.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(directory / 'verified.sqlite')
    db.executescript((ROOT / 'db/0031_ads_delivery.sql').read_text())
    statement = f"INSERT INTO {TABLE} ({','.join(COLUMNS)}) VALUES ({','.join('?' for _ in COLUMNS)})"
    stamp = int(time.time() * 1000)
    keys, dates, totals, count, advertised_counts = set(), set(), {}, 0, set()
    db.execute('BEGIN')
    for line in args.source.open():
        row = json.loads(line)
        date = dt.date.fromisoformat(row['period'])
        if not args.start <= date <= args.end:
            raise ValueError(('Unexpected date', date))
        week = date - dt.timedelta(days=(date.weekday() + 2) % 7)
        if (row['week_start'], row['week_end']) != (str(week), str(week + dt.timedelta(days=6))):
            raise ValueError(('Invalid business week', date))
        key = tuple(row[field] for field in ['period', 'channel', 'country', 'platform'])
        if not all(key) or key in keys or row['platform'] not in ['WEB', 'APP']:
            raise ValueError(('Duplicate/invalid key', key))
        keys.add(key)
        dates.add(date)
        advertised_counts.add(int(row['source_row_count']))
        for index, field in enumerate(METRICS):
            value = row[field]
            if value is None:
                if index <= 4:
                    raise ValueError(('Missing required metric', field, key))
            else:
                number = Decimal(str(value))
                if not number.is_finite() or number < 0:
                    raise ValueError(('Invalid metric', field, key))
                totals[field] = totals.get(field, Decimal(0)) + number
        db.execute(statement, [row[field] for field in COLUMNS[:-1]] + [stamp])
        count += 1
    expected_dates = {args.start + dt.timedelta(days=i) for i in range((args.end - args.start).days + 1)}
    if dates != expected_dates or advertised_counts != {count}:
        raise ValueError(('Incomplete source export', count, advertised_counts, expected_dates - dates))
    db.commit()
    signatures = [dict(zip([c[0] for c in cursor.description], row)) for cursor in [db.execute(signature_query(str(args.start), str(args.end)))] for row in cursor]
    sql_directory = directory / 'upload'
    sql_directory.mkdir(exist_ok=True)
    files, pending, file_size = [], [], 0

    def flush():
        nonlocal pending, file_size
        if not pending:
            return
        name = f'{len(files):04d}.sql'
        body = '\n'.join(pending) + '\n'
        (sql_directory / name).write_text(body)
        files.append({'file': name, 'sha256': hashlib.sha256(body.encode()).hexdigest()})
        pending, file_size = [], 0

    # A whole date stays in a single D1 batch, preserving per-date atomic publication.
    for day in sorted(dates):
        statements = [f'DELETE FROM {TABLE} WHERE period={quote(day)};']
        values, size = [], 0
        for row in db.execute(f"SELECT {','.join(COLUMNS)} FROM {TABLE} WHERE period=? ORDER BY channel,country,platform", [str(day)]):
            item = '(' + ','.join(quote(value) for value in row) + ')'
            if size + len(item.encode()) > 30000 and values:
                statements.append(f"INSERT INTO {TABLE} ({','.join(COLUMNS)}) VALUES " + ','.join(values) + ';')
                values, size = [], 0
            values.append(item)
            size += len(item.encode())
        if values:
            statements.append(f"INSERT INTO {TABLE} ({','.join(COLUMNS)}) VALUES " + ','.join(values) + ';')
        day_body = '\n'.join(statements)
        if file_size + len(day_body.encode()) > 450000:
            flush()
        pending.extend(statements)
        file_size += len(day_body.encode())
    flush()
    db.close()
    manifest = {'warehouseSource': SOURCE, 'target': TABLE, 'dateBasis': 'delivery_date', 'registrationBasis': 'D0',
                'start': str(args.start), 'end': str(args.end), 'rows': count, 'days': len(dates),
                'sourceSha256': digest, 'preparedAt': stamp, 'totals': {k: str(v) for k, v in totals.items()},
                'signatures': signatures, 'uploadFiles': files}
    manifest_file.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'rows': count, 'days': len(dates), 'files': len(files), 'sha256': digest}), flush=True)


def upload(args):
    manifest = json.loads((args.directory / 'manifest.json').read_text())
    remote(file=ROOT / 'db/0031_ads_delivery.sql')
    checkpoint_file = args.directory / 'uploaded.json'
    checkpoint = json.loads(checkpoint_file.read_text()) if checkpoint_file.exists() else {}
    for i, entry in enumerate(manifest['uploadFiles']):
        file = args.directory / 'upload' / entry['file']
        if hashlib.sha256(file.read_bytes()).hexdigest() != entry['sha256']:
            raise ValueError('Upload artifact changed')
        if checkpoint.get(entry['file']) == entry['sha256']:
            continue
        remote(file=file)
        checkpoint[entry['file']] = entry['sha256']
        checkpoint_file.write_text(json.dumps(checkpoint, indent=2) + '\n')
        print(f"Uploaded {i + 1}/{len(manifest['uploadFiles'])} batches", flush=True)


def verify(args):
    manifest = json.loads((args.directory / 'manifest.json').read_text())
    actual = remote(signature_query(manifest['start'], manifest['end']))
    expected = {(r['period'], r['platform']): r for r in manifest['signatures']}
    observed = {(r['period'], r['platform']): r for r in actual}
    if set(expected) != set(observed):
        raise ValueError('Remote dates/platforms do not match local source')
    max_difference = Decimal(0)
    for key, row in expected.items():
        other = observed[key]
        if row['n'] != other['n']:
            raise ValueError(('Remote row count mismatch', key))
        for metric in METRICS:
            x, y = row[metric], other[metric]
            if x is None or y is None:
                if x != y:
                    raise ValueError(('NULL mismatch', key, metric))
            else:
                difference = abs(Decimal(str(x)) - Decimal(str(y)))
                max_difference = max(max_difference, difference)
                if difference > Decimal('0.00001'):
                    raise ValueError(('Remote aggregate mismatch', key, metric, difference))
    metadata = [1, SOURCE, 'delivery_date', 'D0', manifest['start'], manifest['end'], manifest['rows'], manifest['sourceSha256'], int(time.time() * 1000)]
    remote('INSERT OR REPLACE INTO pollo_da_ads_delivery_import VALUES (' + ','.join(quote(x) for x in metadata) + ')')
    result = {'verified': True, 'rows': sum(r['n'] for r in actual), 'dayPlatformGroups': len(actual),
              'metricsPerGroup': len(METRICS), 'maxNumericDifference': str(max_difference), 'warehouseSource': SOURCE}
    (args.directory / 'remote-verification.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(result), flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(__doc__)
    parser.add_argument('command', choices=['prepare', 'upload', 'verify'])
    parser.add_argument('--directory', required=True, type=Path)
    parser.add_argument('--source', type=Path)
    parser.add_argument('--start', type=dt.date.fromisoformat, default=dt.date(2026, 1, 1))
    parser.add_argument('--end', type=dt.date.fromisoformat, default=dt.date(2026, 11, 30))
    arguments = parser.parse_args()
    {'prepare': prepare, 'upload': upload, 'verify': verify}[arguments.command](arguments)
