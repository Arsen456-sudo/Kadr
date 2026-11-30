"""Validate bundled localization coverage and printf arguments without external packages."""
import json,re,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
PH=re.compile(r'%(?:\d+\$)?[@diufFeEgGsScClL]')
LITERAL=re.compile(r'\bL\("((?:\\.|[^"\\])*)"')

def read(path):return json.loads(path.read_text(encoding='utf-8'))
def validate():
    config=read(ROOT/'ios/Localization/languages.json')
    locales=set(config['targets'])|set(config['variants'])
    inventory=read(ROOT/'ios/Localization/inventory.json')
    catalog=read(ROOT/'ios/Sources/Localizable.xcstrings')
    assert catalog['sourceLanguage']=='en'
    assert set(catalog['strings'])==set(inventory),'Catalog and UI inventory differ'
    for key,entry in catalog['strings'].items():
        assert set(entry['localizations'])==locales,('Missing language',key)
        signature=sorted(PH.findall(key.replace('%%','')))
        for locale,translation in entry['localizations'].items():
            unit=translation['stringUnit'];value=unit['value']
            assert unit['state'] in ['translated','needs_review'] and value.strip(),(locale,key,'Empty translation')
            assert sorted(PH.findall(value.replace('%%','')))==signature,(locale,key,'Broken format arguments')
            assert '\ufffd' not in value and '<unk>' not in value,(locale,key,'Broken encoding')
            assert len(value)<max(240,len(key)*4),(locale,key,'Unexpected expansion')
            assert not re.search(r'(\b\w{3,}\b)(?:\W+\1){4}',value,re.I),(locale,key,'Repeated output')
    for path in (ROOT/'ios/Sources').glob('*.swift'):
        text=path.read_text(encoding='utf-8')
        for match in LITERAL.finditer(text):
            key=json.loads('"'+match[1]+'"')
            assert key in inventory,(path.name,key,'Missing UI key')
    for entry in read(ROOT/'ios/Sources/Updates.json'):
        strings=[entry['title']]+entry['summary']+[s[k] for s in entry['sections'] for k in ['title','detail']]
        assert all(key in inventory for key in strings),('Missing update notes',entry['version'])
    info=read(ROOT/'ios/Sources/InfoPlist.xcstrings')
    assert info['sourceLanguage']=='en'
    assert set(info['strings'])=={'NSCameraUsageDescription','NSMicrophoneUsageDescription','CFBundleDisplayName'}
    for key,entry in info['strings'].items():
        assert set(entry['localizations'])==locales,(key,'Missing permission translation')
        assert all(v['stringUnit']['value'].strip() for v in entry['localizations'].values())
    assert catalog['strings']['Профіль']['localizations']['en']['stringUnit']['value']=='Profile'
    assert catalog['strings']['Профіль']['localizations']['uk']['stringUnit']['value']=='Профіль'
    assert set(read(ROOT/'ios/Localization/coverage.json')['localizations'])==locales
    print(f'Validated {len(inventory)} UI keys across {len(locales)} localizations and localized app permissions')

if __name__=='__main__':
    try:validate()
    except (AssertionError,KeyError,ValueError) as error:
        print('Localization validation failed:',error,file=sys.stderr);sys.exit(1)
