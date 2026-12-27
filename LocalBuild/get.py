import os,json,subprocess as sp,pathlib,concurrent.futures as cf
def fetch(pin):
 n=pin['identity']
 if n in ['pow','swift-argument-parser','swift-syntax','open-meteo','lottie-spm','sparkle']:return
 url='https://codeload.github.com/'+pin['location'].split('github.com/')[1].removesuffix('.git')+'/tar.gz/'+pin['state']['revision']
 dst=pathlib.Path('deps',n)
 if (dst/'Package.swift').exists():return
 dst.mkdir(exist_ok=True)
 sp.check_call(['curl','--retry','1','--max-time','90','-fsSL',url,'-o',str(dst)+'.tgz'])
 sp.check_call(['tar','-xzf',str(dst)+'.tgz','-C',dst,'--strip-components=1'])
 print(n,flush=True)
with cf.ThreadPoolExecutor(3) as t:list(t.map(fetch,json.load(open(os.environ['REPO']+'/LocalBuild/Package.resolved'))['pins']))
