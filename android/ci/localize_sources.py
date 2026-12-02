"""Migrate UI strings with a Kotlin-aware lexer; preserve persisted IDs and user content."""
import argparse,json,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'android/app/src/main/java/app/kadr/android'
CYR=re.compile('[\u0400-\u04ff]')
TAGS={'подорожі','музика','спорт','кіно','мистецтво','технології','природа','їжа','ігри','гумор'}
def main():
 args=argparse.ArgumentParser();args.add_argument('mode',choices=['inventory','apply']);options=args.parse_args()
 inventory=json.loads((ROOT/'ios/Localization/inventory.json').read_text(encoding='utf-8'))
 changed=0
 for path in SOURCE.rglob('*.kt'):
  if path.name in ['Localization.kt','LocalizedResourceIds.kt']:continue
  source=path.read_text(encoding='utf-8');size=len(source)
  def code(start,braced=False):
   out=[];i=start;depth=0
   while i<size:
    c=source[i]
    if c=='}' and braced and depth==0:return ''.join(out),i+1
    if source.startswith('//',i):
     end=source.find('\n',i);end=size if end<0 else end;out.append(source[i:end]);i=end;continue
    if source.startswith('/*',i):
     end=i+2;nested=1
     while end<size and nested:
      if source.startswith('/*',end):nested+=1;end+=2
      elif source.startswith('*/',end):nested-=1;end+=2
      else:end+=1
     out.append(source[i:end]);i=end;continue
    if c=="'":
     end=i+1
     while end<size:
      if source[end]=='\\':end+=2
      elif source[end]=="'":end+=1;break
      else:end+=1
     out.append(source[i:end]);i=end;continue
    if c=='"':
     value,end=string(i);out.append(value);i=end;continue
    if c=='{':depth+=1
    if c=='}':depth-=1
    out.append(c);i+=1
   return ''.join(out),i
  def string(start):
   i=start+1;raw=[];rendered=[];arguments=[]
   while i<size:
    c=source[i]
    if c=='"':break
    if c=='\\':raw.append(source[i:i+2]);rendered.append(source[i:i+2]);i+=2;continue
    if c=='$':
     if i+1<size and source[i+1]=='{':
      expression,end=code(i+2,True);arguments.append(expression);rendered.append('${'+expression+'}');raw.append('__KADR_VAR_'+str(len(arguments))+'__');i=end;continue
     match=re.match(r'\$([A-Za-z_][A-Za-z0-9_]*)',source[i:])
     if match:
      arguments.append(match[1]);raw.append('__KADR_VAR_'+str(len(arguments))+'__');rendered.append(match[0]);i+=len(match[0]);continue
    raw.append(c);rendered.append(c);i+=1
   raw=''.join(raw)
   key=json.loads('"'+raw.replace('\\$','$').replace("\\'", "'")+'"')
   if arguments:key=key.replace('%','%%')
   for n in range(1,len(arguments)+1):key=key.replace('__KADR_VAR_'+str(n)+'__',f'%{n}$@')
   localized=bool(re.search(r'\bL\s*\(\s*$',source[max(0,start-20):start]))
   selected=CYR.search(key) and key not in TAGS and not key.startswith(('Big Buck Bunny','Sintel •'))
   if selected:inventory.setdefault(key,[]).append({'file':path.name,'line':source[:start].count('\n')+1})
   if selected and not localized:
    value=json.dumps(key,ensure_ascii=False).replace('$','\\$')
    return 'L('+value+('' if not arguments else ', '+', '.join(arguments))+')',i+1
   return '"'+''.join(rendered)+'"',i+1
  text,_=code(0)
  if 'L(' in text and not re.search(r'package app\.kadr\.android\s*\n',text):
   if 'import app.kadr.android.L\n' not in text:text=re.sub(r'(package [^\n]+\n)',r'\1\nimport app.kadr.android.L\n',text,count=1)
  if options.mode=='apply' and text!=source:path.write_bytes(text.encode('utf-8'));changed+=1
 for entry in json.loads((ROOT/'android/app/src/main/assets/Updates.json').read_text(encoding='utf-8')):
  for text in [entry['title']]+entry['summary']+[s[k] for s in entry['sections'] for k in ['title','detail']]:inventory.setdefault(text,[]).append({'file':'AndroidUpdates.json'})
 for text in re.findall(r"'((?:\\.|[^'\\])*)'",(ROOT/'backend/cloud/worker.mjs').read_text(encoding='utf-8')):
  if CYR.search(text):inventory.setdefault(text,[]).append({'file':'worker.mjs'})
 (ROOT/'android/Localization/inventory.json').write_text(json.dumps(inventory,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
 print('Android inventory:',len(inventory),'keys; changed source files:',changed)
if __name__=='__main__':main()
