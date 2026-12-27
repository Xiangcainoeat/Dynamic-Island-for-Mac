import pathlib as p,re,json
import os
src=p.Path(os.environ['REPO'])/'DynamicIsland'
out={'':{'swift-dependencies':'obj/main.swiftdeps'}}
for file in sorted(src.rglob('*.swift')):
 s=file.read_text()
 s=re.sub(r'^#Preview[^\n]*\{.*?^}', '',s,flags=re.S|re.M)
 dest=p.Path('local')/('ProductLinks.swift' if file.name=='constants.swift' else file.name)
 assert str(dest) not in out
 dest.parent.mkdir(exist_ok=True)
 if not dest.exists() or dest.read_text()!=s:dest.write_text(s)
 out[str(dest)]={'object':'obj/'+dest.stem+'.o','swift-dependencies':'obj/'+dest.stem+'.swiftdeps','dependencies':'obj/'+dest.stem+'.d'}
open('map.json','w').write(json.dumps(out))
open('files.txt','w').write('\n'.join('"'+k+'"' for k in out if k))
