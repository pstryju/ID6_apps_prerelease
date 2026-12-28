"""Compile EN/PL resources into Evo's native TextDB and runtime text IDs."""
import json
from pathlib import Path
import re
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parents[1]/'native'
RES=Path(__file__).with_name('boostdeck-i18n')

def compile_resources(xml_path):
    en=json.loads((RES/'en.json').read_text(encoding='utf-8'))
    pl=json.loads((RES/'pl.json').read_text(encoding='utf-8'))
    if en.keys()!=pl.keys(): raise ValueError('EN/PL keys differ')
    pairs={en[k]:pl[k] for k in en}
    parameters=json.loads((RES/'parameters.json').read_text(encoding='utf-8'))
    if parameters['en']!=parameters['pl']: raise ValueError('Parameter names must remain English')
    for text in parameters['en']: pairs[text]=text
    for number in range(1,10):
        for signal in parameters['en']:
            pairs[en['gauge'].format(number=number,signal=signal)]=pl['gauge'].format(number=number,signal=signal)
    options=[['psi','bar','kPa'],['mph','km/h'],['°F','°C'],['Bars','Circular dials'],['Screen + soft chime','Screen only']]
    for row in ('Coolant high','Oil temp high','Oil pressure low'):
        values=['Off']
        for option in range(1,6 if row=='Oil pressure low' else 10):
            if row=='Oil pressure low':
                bar=option*5/14.5037738
                values += [f'{option*5} psi',f'{bar:.2f} bar',f'{bar*100:.0f} kPa']
            else:
                fahrenheit=220+5*(option-1)
                values += [f'{fahrenheit} °F',f'{(fahrenheit-32)/1.8:.1f} °C']
        options.append(values)
    rows=['Pressure','Speed','Temperature','Gauge style','Alert mode','Coolant high','Oil temp high','Oil pressure low']
    for row,values in zip(rows,options):
        for value in values:
            pairs.setdefault(value,pl.get(value,value))
            pairs[f'{row}: {value}']=f'{pl[row]}: {pl.get(value,value)}'
    alarms=['Oil pressure low','Coolant hot','Oil temp high']
    for mask in range(1,8):
        selected=[s for i,s in enumerate(alarms) if mask&(1<<i)]
        pairs[' | '.join(selected)]=' | '.join(pl[s] for s in selected)
    pairs['BoostDeck']='BoostDeck'
    pairs['']=''
    tree=ET.parse(xml_path); app=tree.find('pluginApp'); models=app.find('models')
    # Add static UI texts that are intentionally identical (app name, units).
    for node in app.iter():
        text=node.get('text')
        if text: pairs.setdefault(text,pl.get(next((k for k,v in en.items() if v==text),''),text))
    ids={text:1000+i for i,text in enumerate(sorted(pairs))}
    used={int(m.get('id')) for m in models}; model=60000
    for node in list(app.iter()):
        text=node.get('text')
        if node.tag=='pluginApp' or not text or node.get('textModel') or (node.tag=='button' and node.get('model')): continue
        while model in used: model+=1
        ET.SubElement(models,'textIdModel',id=str(model),textId=str(ids[text]))
        node.set('model' if node.tag=='button' else 'textModel',str(model));node.attrib.pop('text',None);used.add(model);model+=1
    dynamic={118,119,360,552,562}|set(range(340,349))|set(range(370,379))|set(range(120,128))|{700+20*r+c for r,values in enumerate(options) for c in range([3,2,2,2,2,10,10,6][r])}
    for node in models:
        if int(node.get('id')) in dynamic:
            node.tag='textIdModel';node.attrib.pop('modelType',None);node.set('textId',str(ids['BoostDeck settings'] if int(node.get('id'))==118 else ids['']))
    ET.indent(tree,space='  ');tree.write(xml_path,encoding='utf-8',xml_declaration=True)
    manifest=ROOT/'manifests/BoostDeck.manifest';mt=ET.parse(manifest)
    params=mt.find('./config/parameters')
    if params.find('TextDBFile') is None:ET.SubElement(params,'TextDBFile').text='{pluginDir}/BoostDeck_ALL_Texts.zip'
    ET.indent(mt,space='  ');mt.write(manifest,encoding='utf-8',xml_declaration=True)
    with ZipFile(ROOT/'manifests/BoostDeck_ALL_Texts.zip','w',ZIP_DEFLATED) as archive:
        for lang in ('en-UK','en-US','pl','de','fr-FR','fr-CA','it','es-ES','es-US','ru','pt','hu','tr','nl','sv','cs','ja','ko','zh-CN','zh-TW'):
            body=''.join(f'{ids[text]}={pairs[text] if lang=="pl" else text}\n' for text in sorted(pairs))
            archive.writestr(ZipInfo(lang+'.txt'),body.encode('utf-8'),compress_type=ZIP_DEFLATED)
    def literal(text):
        return '"'+''.join('\\%03o'%b if b>=127 or b<32 else '\\'+chr(b) if chr(b) in '\\"' else chr(b) for b in text.encode('latin-1'))+'"'
    header='// Generated from boostdeck-i18n resources.\n#include <string.h>\n'
    header+='static const struct { const char* text; unsigned id; } boost_text_entries[]={\n'
    header+=''.join('        {%s,%du},\n'%(literal(text),ids[text]) for text in sorted(pairs))
    header+='};\nstatic inline unsigned boost_text_id(const char* text) {\n    for(unsigned i=0;i<sizeof boost_text_entries/sizeof boost_text_entries[0];++i) if(!strcmp(text,boost_text_entries[i].text)) return boost_text_entries[i].id;\n    return %du;\n}\n'%ids['Unavailable']
    header+='static inline const char* boost_text_english(unsigned id) { for(unsigned i=0;i<sizeof boost_text_entries/sizeof boost_text_entries[0];++i) if(boost_text_entries[i].id==id)return boost_text_entries[i].text; return "Unavailable"; }\n'
    (ROOT/'src/plugins/boost_texts.h').write_text(header,encoding='ascii')

if __name__=='__main__':compile_resources(ROOT/'manifests/BoostDeck.xml')
