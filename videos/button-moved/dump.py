import numpy as np,json
o=np.load('motion.npz');json.dump(dict(ptr=o['ptr'][::8].round(1).tolist(),hold=o['hold'][::8].round(3).tolist(),n=len(o['ptr'])//8),open('ptr.json','w'))
