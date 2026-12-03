"""Validate a local renewal cohort export, publish isolated D1, reconcile every slice."""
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
TABLE = 'pollo_da_renewal_cohort_daily'
SOURCE = 'mc_prd.ads_pollo_transaction_renewal_cohort_daily_dip'
COLUMNS = ['period','week_start','week_end','platform_type','plan_tier','plan_cycle',
           'expire_sub_cnt','expire_user_cnt','expire_amount_usd',
           'renew_7d_sub_cnt','renew_7d_user_cnt','renew_7d_amount_usd',
           'renew_7d_auto_sub_cnt','renew_7d_auto_user_cnt','renew_7d_auto_amount_usd',
           'renew_7d_amount_rate','renew_7d_auto_amount_rate','renew_7d_auto_user_rate',
           'is_7d_closed','source_etl_time','updated_at']
KEY = ['period','platform_type','plan_tier','plan_cycle']
NUMBERS = COLUMNS[6:19]


def remote(sql=None, file=None):
    command=['pollocloud','db','execute','--name','pollo-ai','--json']
    command += ['--file',str(file)] if file else ['--command',sql]
    for attempt in range(3):
        result=subprocess.run(command,capture_output=True,text=True,timeout=120)
        if result.returncode==0:
            payload=json.loads(result.stdout[result.stdout.index('['):])
            if all(item.get('success') for item in payload):return [row for item in payload for row in item.get('results',[])]
        if attempt==2:raise RuntimeError(result.stderr or result.stdout)
        time.sleep(2**attempt)


def quote(value):
    if value is None:return 'NULL'
    if isinstance(value,(int,float,Decimal)):
        if not Decimal(str(value)).is_finite():raise ValueError('non-finite number')
        return str(value)
    return "'"+str(value).replace("'","''")+"'"


def prepare(args):
    response=json.loads((args.directory/'query-response.json').read_text())
    if not response['success'] or response['truncated']:raise ValueError('Incomplete warehouse query')
    source=Path(response['outputPath']);digest=hashlib.sha256(source.read_bytes()).hexdigest()
    manifest_file=args.directory/'manifest.json'
    if manifest_file.exists():
        if json.loads(manifest_file.read_text())['sha256']!=digest:raise ValueError('Export changed')
        print('Prepared snapshot unchanged');return
    db=sqlite3.connect(args.directory/'verified.sqlite')
    db.executescript((ROOT/'db/0032_renewal_cohort.sql').read_text())
    stamp=int(time.time()*1000);rows=[json.loads(line) for line in source.read_text().splitlines() if line.strip()]
    if len(rows)!=response['rowCount']:raise ValueError('Row count mismatch')
    dates=set();keys=set()
    for r in rows:
        day=dt.date.fromisoformat(r['period']);week=day-dt.timedelta(days=(day.weekday()+2)%7)
        if not args.start<=day<=args.end or r['week_start']!=str(week) or r['week_end']!=str(week+dt.timedelta(days=6)):raise ValueError('Date/week invalid')
        key=tuple(r[k] for k in KEY)
        if key in keys or not all(key) or r['source_row_count']!=len(rows):raise ValueError('Invalid key/completeness')
        keys.add(key);dates.add(day)
        for name in NUMBERS:
            value=r[name]
            if value is None and name.endswith('_rate'):continue
            if value is None or not Decimal(str(value)).is_finite() or Decimal(str(value))<0:raise ValueError(('Invalid number',name,key))
        if r['platform_type'] not in ['ALL','WEB','APP','IOS','ANDROID','UNKNOWN'] or r['is_7d_closed'] not in [0,1]:raise ValueError('Invalid scope')
        for n,d,rate in [('renew_7d_amount_usd','expire_amount_usd','renew_7d_amount_rate'),('renew_7d_auto_amount_usd','expire_amount_usd','renew_7d_auto_amount_rate'),('renew_7d_auto_user_cnt','expire_user_cnt','renew_7d_auto_user_rate')]:
            expected=Decimal(str(r[n]))/Decimal(str(r[d])) if Decimal(str(r[d])) else None
            if expected is None:
                if r[rate] is not None:raise ValueError('Zero denominator must have NULL rate')
            elif r[rate] is None or abs(Decimal(str(r[rate]))-expected)>Decimal('0.0000000001')*max(1,expected):raise ValueError('Rate mismatch')
        r['updated_at']=stamp
        db.execute(f"INSERT INTO {TABLE} ({','.join(COLUMNS)}) VALUES ({','.join('?' for _ in COLUMNS)})",[r[c] for c in COLUMNS])
    expected_dates={args.start+dt.timedelta(days=i) for i in range((args.end-args.start).days+1)}
    if dates!=expected_dates:raise ValueError('Missing date')
    for day in dates:
        for scope in ['ALL','WEB','APP','IOS','ANDROID']:
            if (str(day),scope,'ALL','ALL') not in keys:raise ValueError('Missing distinct rollup')
    db.commit()
    directory=args.directory/'upload';directory.mkdir(exist_ok=True)
    pending=[];size=0;files=[]
    def flush():
        nonlocal pending,size
        if not pending:return
        name=f'batch-{len(files)+1:03}.sql';body='\n'.join(pending)+'\n'
        (directory/name).write_text(body)
        files.append({'file':name,'sha256':hashlib.sha256(body.encode()).hexdigest()});pending=[];size=0
    for date in sorted(dates):
        values=[','.join(quote(r[c]) for c in COLUMNS) for r in rows if r['period']==str(date)]
        body=f"DELETE FROM {TABLE} WHERE period={quote(str(date))};\nINSERT INTO {TABLE} ({','.join(COLUMNS)}) VALUES "+','.join('('+v+')' for v in values)+';'
        if size+len(body.encode())>450000:flush()
        pending.append(body);size+=len(body.encode())
    flush();db.close()
    manifest={'source':SOURCE,'target':TABLE,'start':str(args.start),'end':str(args.end),'rows':len(rows),'days':len(dates),'sha256':digest,'preparedAt':stamp,'uploadFiles':files}
    manifest_file.write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(manifest),flush=True)


def upload(args):
    manifest=json.loads((args.directory/'manifest.json').read_text())
    remote(file=ROOT/'db/0032_renewal_cohort.sql')
    checkpoint_file=args.directory/'uploaded.json';checkpoint=json.loads(checkpoint_file.read_text()) if checkpoint_file.exists() else {}
    for i,entry in enumerate(manifest['uploadFiles']):
        file=args.directory/'upload'/entry['file']
        if hashlib.sha256(file.read_bytes()).hexdigest()!=entry['sha256']:raise ValueError('Upload changed')
        if checkpoint.get(entry['file'])==entry['sha256']:continue
        remote(file=file);checkpoint[entry['file']]=entry['sha256'];checkpoint_file.write_text(json.dumps(checkpoint,indent=2)+'\n')
        print(f"Uploaded {i+1}/{len(manifest['uploadFiles'])} batches",flush=True)


def verify(args):
    manifest=json.loads((args.directory/'manifest.json').read_text());db=sqlite3.connect(args.directory/'verified.sqlite');db.row_factory=sqlite3.Row
    maxdiff=Decimal(0);checked=0
    # Compare actual dimensions and every numeric metric, not only aggregate totals.
    for first in range(0,(args.end-args.start).days+1,14):
        start=args.start+dt.timedelta(days=first);end=min(start+dt.timedelta(days=13),args.end)
        sql=f"SELECT {','.join(COLUMNS[:-1])} FROM {TABLE} WHERE period BETWEEN {quote(str(start))} AND {quote(str(end))} ORDER BY {','.join(KEY)}"
        expected={tuple(r[k] for k in KEY):dict(r) for r in db.execute(sql)}
        actual={tuple(r[k] for k in KEY):r for r in remote(sql)}
        if set(expected)!=set(actual):raise ValueError('Remote dimension mismatch')
        for key,row in expected.items():
            other=actual[key]
            for column in COLUMNS[:-1]:
                x,y=row[column],other[column]
                if column in NUMBERS and x is not None and y is not None:
                    diff=abs(Decimal(str(x))-Decimal(str(y)));maxdiff=max(maxdiff,diff)
                    if diff>Decimal('0.00000001'):raise ValueError(('Remote metric mismatch',key,column,x,y))
                elif x!=y:raise ValueError(('Remote value mismatch',key,column,x,y))
            checked+=1
        print(f'Verified through {end}: {checked} rows',flush=True)
    if checked!=manifest['rows']:raise ValueError('Remote count mismatch')
    metadata=[1,SOURCE,manifest['start'],manifest['end'],checked,manifest['sha256'],int(time.time()*1000)]
    remote('INSERT OR REPLACE INTO pollo_da_renewal_cohort_import VALUES ('+','.join(quote(v) for v in metadata)+')')
    result={'verified':True,'rows':checked,'days':manifest['days'],'numericColumns':len(NUMBERS),'maxNumericDifference':str(maxdiff),'sourceSha256':manifest['sha256']}
    (args.directory/'remote-verification.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result),flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(__doc__);parser.add_argument('command',choices=['prepare','upload','verify']);parser.add_argument('--directory',required=True,type=Path)
    parser.add_argument('--start',type=dt.date.fromisoformat,default=dt.date(2026,5,26));parser.add_argument('--end',type=dt.date.fromisoformat,default=dt.date(2026,12,2));args=parser.parse_args()
    {'prepare':prepare,'upload':upload,'verify':verify}[args.command](args)
