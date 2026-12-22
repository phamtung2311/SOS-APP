// Helper test Schema Gia đình V2: tạo gia đình thật qua repository thay cho
// circle/pairing V1. head là phụ huynh (head), members thêm với vai trò cho trước.
let seq = 0;
export async function makeFamily(repos, headUid, members = []) {
  seq += 1;
  const family = await repos.families.createFamily({
    id: `fam_test_${seq}_${headUid}`,
    name: `Nhà ${headUid}`,
    createdBy: headUid,
  });
  for (const member of members) {
    const uid = typeof member === 'string' ? member : member.uid;
    const role = typeof member === 'string' ? 'child' : (member.role ?? 'child');
    const relation = typeof member === 'string' ? null : (member.relation ?? null);
    await repos.families.addMember({ familyId: family.id, uid, role, relation });
  }
  return repos.families.getFamily(family.id, headUid);
}
