"""Build static Apple string catalogs from the reviewed glossary and offline drafts."""
import argparse,json,re,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]

def main():
    args=argparse.ArgumentParser();args.add_argument('--cache',type=Path,required=True);args.add_argument('--tools',type=Path,required=True);options=args.parse_args()
    sys.path.insert(0,str(options.tools));from opencc import OpenCC
    config=json.loads((ROOT/'ios/Localization/languages.json').read_text())
    inventory=json.loads((ROOT/'ios/Localization/inventory.json').read_text(encoding='utf-8'))
    glossary=json.loads((ROOT/'ios/Localization/glossary.json').read_text(encoding='utf-8'))
    translations={}
    for locale in config['targets']:
        data=json.loads((options.cache/(locale+'.json')).read_text(encoding='utf-8'))
        missing=set(inventory)-set(data);assert not missing,(locale,len(missing))
        translations[locale]={key:glossary.get(locale,{}).get(key,data[key]) for key in inventory}
    for locale,parent in config['variants'].items():
        values=dict(translations[parent])
        if locale.startswith('zh-Hant') or locale=='zh-HK':
            convert=OpenCC('s2hk' if locale in ['zh-Hant-HK','zh-HK'] else 's2t')
            values={key:convert.convert(value) for key,value in values.items()}
        if locale in ['en-GB','en-AU']:
            values={key:value.replace('color','colour').replace('Color','Colour').replace('gray','grey').replace('Gray','Grey') for key,value in values.items()}
        values.update({key:value for key,value in glossary.get(locale,{}).items() if key in inventory})
        translations[locale]=values
    catalog={'sourceLanguage':'en','strings':{},'version':'1.0'}
    for key,locations in inventory.items():
        entry={'extractionState':'manual','comment':'UI: '+', '.join(sorted({item['file'] for item in locations})),'localizations':{}}
        signature=sorted(re.findall(r'%\d+\$@',key))
        for locale,values in translations.items():
            value=values[key]
            if key=='Кадр':value='Кадр' if locale in ['uk','ru'] else 'Kadr'
            assert value.strip(),(locale,key)
            assert sorted(re.findall(r'%\d+\$@',value))==signature,(locale,key,value)
            assert '\ufffd' not in value and '<unk>' not in value,(locale,key)
            parent=config['variants'].get(locale,locale)
            reviewed=parent in ['en','uk'] or key in glossary.get(locale,{}) or key in glossary.get(parent,{}) or key=='Кадр'
            entry['localizations'][locale]={'stringUnit':{'state':'translated' if reviewed else 'needs_review','value':value}}
        catalog['strings'][key]=entry
    (ROOT/'ios/Sources/Localizable.xcstrings').write_text(json.dumps(catalog,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    permission_keys={'NSMicrophoneUsageDescription':'Запис голосових повідомлень перед надсиланням.','NSCameraUsageDescription':'Сканування QR-кодів профілів.'}
    info={'sourceLanguage':'en','strings':{},'version':'1.0'}
    for name,key in permission_keys.items():
        info['strings'][name]={'extractionState':'manual','localizations':{locale:catalog['strings'][key]['localizations'][locale] for locale in translations}}
    info['strings']['CFBundleDisplayName']={'extractionState':'manual','localizations':{locale:{'stringUnit':{'state':'translated','value':'Кадр' if locale in ['uk','ru'] else 'Kadr'}} for locale in translations}}
    (ROOT/'ios/Sources/InfoPlist.xcstrings').write_text(json.dumps(info,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    report={'sourceLanguage':'en','localizations':sorted(translations),'keys':len(inventory),'offlineOnly':True,'translationModel':'google/madlad400-3b-mt','modelLicense':'Apache-2.0','linguisticReview':'Machine drafts with curated UI glossary; full native-speaker review is pending','glossaryOverrides':{locale:len(values) for locale,values in glossary.items()},'pendingReview':{locale:sum(entry['localizations'][locale]['stringUnit']['state']=='needs_review' for entry in catalog['strings'].values()) for locale in translations}}
    (ROOT/'ios/Localization/coverage.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    print('Built catalogs:',len(translations),'localizations,',len(inventory),'keys')
if __name__=='__main__':main()
