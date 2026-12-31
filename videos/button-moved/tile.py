import sys,glob;from PIL import Image
f=sorted(glob.glob(sys.argv[1]+'/*.png'));c=int(sys.argv[2]);w=int(sys.argv[3]);h=w*9//16
S=Image.new('RGB',(c*w,-(-len(f)//c)*h))
for i,x in enumerate(f): S.paste(Image.open(x).convert('RGB').resize((w,h),Image.LANCZOS),(i%c*w,i//c*h))
S.save('tile.png')
