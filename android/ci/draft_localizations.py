"""Offline translation drafting tool. Model/runtime live in a developer cache, never in the app.
Use check_localization.py and linguistic review before accepting the generated catalog.
"""
import argparse,json,os,re,sys,time
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
PH=re.compile(r'%\d+\$@')

def main():
    args=argparse.ArgumentParser()
    args.add_argument('--tools',type=Path,required=True);args.add_argument('--model',type=Path,required=True)
    args.add_argument('--cache',type=Path,required=True);args.add_argument('--target',default='all');args.add_argument('--repair-copies',action='store_true')
    options=args.parse_args();sys.path.insert(0,str(options.tools))
    directories={str(p.parent) for p in (options.tools/'nvidia').rglob('*.dll')}
    handles=[os.add_dll_directory(p) for p in directories]
    os.environ['PATH']=os.pathsep.join(directories)+os.pathsep+os.environ['PATH']
    import ctranslate2,sentencepiece as spm
    languages=json.loads((ROOT/'android/Localization/languages.json').read_text())['targets']
    inventory=json.loads((ROOT/'android/Localization/inventory.json').read_text(encoding='utf-8'))
    glossary=json.loads((ROOT/'android/Localization/glossary.json').read_text(encoding='utf-8'))
    options.cache.mkdir(parents=True,exist_ok=True)
    tr=ctranslate2.Translator(str(options.model),device='cuda',compute_type='int8_float16',intra_threads=4)
    sp=spm.SentencePieceProcessor(model_file=str(options.model/'spiece.model'))
    def normalize(text):
        text=re.sub(r'[%％]\s*([0-9]+)\s*[$＄]\s*[@＠]',lambda m:'%'+str(int(m[1]))+'$@',text)
        return text.strip()
    def sentences(text):return [p for p in re.split(r'(?<=[.!?])\s+(?=[A-ZА-ЯІЇЄҐ])',text) if p]
    def translate(items,code):
        tokens=[sp.encode('<2'+code+'> '+s,out_type=str)+['</s>'] for s in items]
        result=tr.translate_batch(tokens,beam_size=1,max_decoding_length=256,batch_type='tokens',max_batch_size=4096, no_repeat_ngram_size=4, repetition_penalty=1.05)
        values=[normalize(sp.decode_pieces(r.hypotheses[0])) for r in result]
        # Short title-case English labels can be mistaken for proper names.
        retry=[i for i,(source,value) in enumerate(zip(items,values)) if source.casefold()==value.casefold() and source and source[0].isupper() and len(source)<75 and not any(word in source for word in ['Kadr','Google','Apple','QR','HTTPS','VoiceOver'])]
        if retry:
            inputs=[items[i][0].lower()+items[i][1:] for i in retry]
            drafts=tr.translate_batch([sp.encode('<2'+code+'> '+s,out_type=str)+['</s>'] for s in inputs],beam_size=4,max_decoding_length=100,batch_type='tokens',max_batch_size=4096,no_repeat_ngram_size=4)
            for i,draft in zip(retry,drafts):
                value=normalize(sp.decode_pieces(draft.hypotheses[0]))
                values[i]=value[:1].upper()+value[1:]
        return values
    targets=['en'] if options.target=='en' else [options.target] if options.target!='all' else ['en','uk']+[x for x in languages if x not in ['en','uk']]
    english=json.loads((options.cache/'en.json').read_text(encoding='utf-8')) if (options.cache/'en.json').exists() else {}
    for locale in targets:
        started=time.monotonic();destination=options.cache/(locale+'.json')
        values=json.loads(destination.read_text(encoding='utf-8')) if destination.exists() else {}
        values.update({k:v for k,v in glossary.get(locale,{}).items() if k in inventory})
        if locale=='uk':
            values={key:glossary.get('uk',{}).get(key,key) for key in inventory}
        if options.repair_copies and locale not in ['en','uk']:
            values={key:value for key,value in values.items() if key in glossary.get(locale,{}) or key=='Кадр' or value.casefold()!=english.get(key,'').casefold()}
        missing=[k for k in inventory if k not in values]
        # Group similar-length phrases to keep GPU decoding efficient.
        missing.sort(key=lambda key:len(english.get(key,key)))
        issues=[]
        for first in range(0,len(missing),64):
            keys=missing[first:first+64];units=[];ranges=[]
            for key in keys:
                source=key if locale=='en' else english[key]
                parts=sentences(source);ranges.append((len(units),len(parts)));units+=parts
            results=translate(units,languages[locale])
            for key,(offset,count) in zip(keys,ranges):
                source=key if locale=='en' else english[key]
                value=' '.join(results[offset:offset+count])
                if sorted(PH.findall(value))!=sorted(PH.findall(source)):
                    # Translate surrounding segments separately rather than allowing a lost variable.
                    pieces=re.split(r'(%\d+\$@)',source)
                    translate_indices=[i for i,p in enumerate(pieces) if p.strip() and not PH.fullmatch(p)]
                    translated=translate([pieces[i].strip() for i in translate_indices],languages[locale])
                    for i,text in zip(translate_indices,translated):
                        pieces[i]=(' ' if pieces[i].startswith(' ') else '')+text+(' ' if pieces[i].endswith(' ') else '')
                    value=''.join(pieces);issues.append(key)
                if source.endswith(' '):value=value.rstrip()+' '
                if source.startswith(' '):value=' '+value.lstrip()
                if locale not in ['zh-Hans','ja','th']:
                    value=re.sub(r'(?<=[^\W\d_])(?=%\d+\$@)',' ',value)
                values[key]=value
            destination.write_text(json.dumps(values,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
            if first%128==0:print(locale,first+len(keys),'/',len(missing),flush=True)
        destination.write_text(json.dumps(values,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
        (options.cache/(locale+'.review.json')).write_text(json.dumps({'formatFallbackKeys':issues,'machineDraft':locale not in ['en','uk'],'manualOverrides':len(glossary.get(locale,{}))},ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
        if locale=='en':english=values
        print('Finished',locale,len(values),'keys in',round(time.monotonic()-started,1),'seconds',flush=True)

if __name__=='__main__':main()
