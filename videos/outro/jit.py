import numpy as np
o=np.load('motion.npz')
for q in (8,6,4):
    x=o['curves'][::4,:,:,q]; a=np.diff(x,2,axis=0); f=(a[1:]*a[:-1]).sum(-1); m=np.minimum(np.linalg.norm(a[1:],axis=-1),np.linalg.norm(a[:-1],axis=-1))
    l=[(float(round(k/60,2)),int(s),int(j),float(m[k,s,j].round(2))) for k,s,j in zip(*np.where((f<0)&(m>.035)))]; print(q,len(l),l[:40])
