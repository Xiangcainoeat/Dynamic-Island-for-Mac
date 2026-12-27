source common.sh
python3 - <<'PY'
import json,pathlib
files=[val['object'] for n,val in json.load(open('map.json')).items() if n]
files+=['obj/lottie.o','obj/bridge.o','obj/audio.o']
files+=list(map(str,pathlib.Path('deps/.build/debug').glob('*.build/*.swift.o')))
open('objects.txt','w').write('\n'.join('"'+i+'"' for i in files))
PY
swiftc "${flags[@]}" -o AtollLocal @objects.txt -framework Sparkle -framework Lottie -framework IOKit -framework Accelerate -framework Carbon -lc++ -Xlinker -rpath -Xlinker @executable_path/../Frameworks
