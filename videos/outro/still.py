import sys; from film import *
ts=[float(x) for x in sys.argv[3:]]; c=int(sys.argv[2]); w=1600//c*1; S=Image.new('RGB',(c*w,-(-len(ts)//c)*(w*9//16)))
for n,t in enumerate(ts): S.paste(Image.frombytes('RGB',(W,HH),compose((sys.argv[1],min(round(t*60),899)))).resize((w,w*9//16),Image.LANCZOS),(n%c*w,n//c*(w*9//16)))
S.save('still.png')
