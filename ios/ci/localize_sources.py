"""Maintain the manual string catalog without changing persisted identifiers or user content.
Requires tree-sitter and tree-sitter-swift for the one-time source migration.
"""
import argparse,json,re,os,sys
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
SOURCES=ROOT/'ios/Sources'
INVENTORY=ROOT/'ios/Localization/inventory.json'
CYRILLIC=re.compile(r'[\u0400-\u04ff]')

def parser():
    import tree_sitter,tree_sitter_swift
    return tree_sitter.Parser(tree_sitter.Language(tree_sitter_swift.language()))

def decode_swift(value):
    value=re.sub(r'\\u\{([0-9a-fA-F]+)\}',lambda m:chr(int(m[1],16)),value)
    return json.loads('"'+value+'"')

def already_localized(node,data):
    if data[max(0,node.start_byte-2):node.start_byte]==b'L(':return True
    parent=node.parent
    while parent is not None and parent.type not in ['call_expression','property_declaration','assignment','control_transfer_statement']:
        parent=parent.parent
    return parent is not None and parent.type=='call_expression' and data[parent.start_byte:parent.start_byte+2]==b'L('

def template(node,data):
    start=node.start_byte+1
    raw=data[start:node.end_byte-1]
    expressions=[child for child in node.children if child.type=='interpolated_expression']
    replacements=[]
    for index,expression in enumerate(expressions,1):
        replacements.append((expression.start_byte-2-start,expression.end_byte+1-start,f'__L10N_{index}__'.encode()))
    for a,b,value in reversed(replacements):raw=raw[:a]+value+raw[b:]
    key=decode_swift(raw.decode('utf-8'))
    if expressions:key=key.replace('%','%%')
    for index in range(1,len(expressions)+1):key=key.replace(f'__L10N_{index}__',f'%{index}$@')
    return key,expressions

def literals(tree):
    def walk(node):
        if node.type=='line_string_literal':yield node
        for child in node.children:yield from walk(child)
    return walk(tree.root_node)

def canonical_tag(path,node,data):
    line=data[:node.start_byte].split(b'\n')[-1].strip()
    return path.name in ['StudioUI.swift','PeopleListController.swift'] and line.startswith(b'let tags =')

def inventory():
    result={};swift=parser()
    for path in sorted(SOURCES.glob('*.swift')):
        data=path.read_bytes();tree=swift.parse(data)
        for node in literals(tree):
            direct=''.join(data[c.start_byte:c.end_byte].decode('utf-8') for c in node.children if c.type=='line_str_text')
            if not CYRILLIC.search(direct):continue
            key,_=template(node,data)
            result.setdefault(key,[]).append({'file':path.name,'line':node.start_point.row+1,'canonical':canonical_tag(path,node,data)})
    notes=json.loads((SOURCES/'Updates.json').read_text(encoding='utf-8'))
    for entry in notes:
        for text in [entry['title']]+entry['summary']+[section[key] for section in entry['sections'] for key in ['title','detail']]:result.setdefault(text,[]).append({'file':'Updates.json'})
    for text in ['Запис голосових повідомлень перед надсиланням.','Сканування QR-кодів профілів.']:
        result.setdefault(text,[]).append({'file':'InfoPlist'})
    INVENTORY.write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    print('Inventory:',len(result),'keys')

def apply():
    known=json.loads(INVENTORY.read_text(encoding='utf-8'));swift=parser();changes=0
    for path in sorted(SOURCES.glob('*.swift')):
        data=path.read_bytes();tree=swift.parse(data);edits=[]
        for node in literals(tree):
            direct=''.join(data[c.start_byte:c.end_byte].decode('utf-8') for c in node.children if c.type=='line_str_text')
            if not CYRILLIC.search(direct) or already_localized(node,data) or canonical_tag(path,node,data):continue
            key,expressions=template(node,data)
            assert key in known,(path,key)
            args=[data[n.start_byte:n.end_byte].decode('utf-8') for n in expressions]
            value='L('+json.dumps(key,ensure_ascii=False)+('' if not args else ', '+', '.join(args))+')'
            edits.append((node.start_byte,node.end_byte,value.encode('utf-8')))
        # No inner edit may overlap a rewritten interpolation. Such a key requires a manual context review.
        for first,second in zip(sorted(edits),sorted(edits)[1:]):assert first[1]<=second[0],('Nested literal',path)
        for a,b,value in sorted(edits,reverse=True):data=data[:a]+value+data[b:]
        if edits:path.write_bytes(data);changes+=len(edits)
    print('Localized source literals:',changes)

if __name__=='__main__':
    command=argparse.ArgumentParser();command.add_argument('mode',choices=['inventory','apply']);args=command.parse_args()
    inventory() if args.mode=='inventory' else apply()
