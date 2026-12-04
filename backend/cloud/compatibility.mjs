export function compareVersions(left,right) {
 const valid=/^\d{1,6}\.\d{1,6}\.\d{1,6}$/;
 if(!valid.test(left??'')||!valid.test(right??''))return null;
 const a=left.split('.').map(Number),b=right.split('.').map(Number);
 for(let i=0;i<3;i++)if(a[i]!==b[i])return a[i]>b[i]?1:-1;
 return 0;
}
