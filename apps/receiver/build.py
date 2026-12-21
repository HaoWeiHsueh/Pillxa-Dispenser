"""Build offline with JDK 17+, Android platform 35 and build-tools 36.0.0."""
from pathlib import Path
import subprocess as sp
import os, sys, zipfile, tempfile, shutil

sdk = Path(os.environ['ANDROID_HOME'])
tools = sdk/'build-tools'/'36.0.0'
jar = sdk/'platforms'/'android-35'/'android.jar'
java = Path(os.environ['JAVA_HOME'])/'bin'
os.chdir(Path(__file__).parent)
win = os.name == 'nt'
def tool(name):
    return tools/(name + ('.bat' if name in ('d8','apksigner') else '.exe') if win else name)
def run(*args):
    sp.run(list(map(str,args)),check=True)

with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    classes = tmp/'classes'
    classes.mkdir()
    run(java/'javac','-encoding','UTF-8','--release','8','-cp',jar,'-d',classes,'Main.java','Frames.java','Link.java')
    run(java/'javac','--release','8','-encoding','UTF-8','-cp',classes,'-d',tmp,'Check.java')
    run(java/'java','-cp',str(classes)+os.pathsep+str(tmp),'com.pillxai.receiver.Check')
    run(java/'jar','cf',tmp/'app.jar','-C',classes,'.')
    run(tool('d8'),'--lib',jar,'--min-api','26','--output',tmp,tmp/'app.jar')
    run(tool('aapt2'),'compile','--dir','res','-o',tmp/'res.zip')
    run(tool('aapt2'),'link','-I',jar,'--manifest','AndroidManifest.xml','-o',tmp/'raw.apk',tmp/'res.zip')
    with zipfile.ZipFile(tmp/'raw.apk','a') as z:
        z.write(tmp/'classes.dex','classes.dex')
    run(tool('zipalign'),'-f','4',tmp/'raw.apk',tmp/'aligned.apk')
    key = Path(os.environ['RX_KEYSTORE'])
    run(tool('apksigner'),'sign','--ks',key,'--ks-pass','env:RX_PASSWORD','--v4-signing-enabled','false','--out',tmp/'rx.apk',tmp/'aligned.apk')
    run(tool('apksigner'),'verify','--print-certs',tmp/'rx.apk')
    output = Path('build/Pillxa-RX.apk')
    output.parent.mkdir(exist_ok=True)
    shutil.copyfile(tmp/'rx.apk',output)
    print(output)
