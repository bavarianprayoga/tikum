import { expressionBuilder, sql, type ExpressionBuilder } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Database } from '../database/executor.js';
import { relationshipTo } from './visibility.js';

type ProfileExpressions = ExpressionBuilder<
  Database & { u: Database['profiles'] },
  'u'
>;

/** ProfileSummary columns of `profiles as u` relative to the viewer. */
export function profileSummary(viewerId: string) {
  return (eb: ProfileExpressions) => [
    eb.ref('u.id').as('id'),
    eb.ref('u.username').as('username'),
    eb.ref('u.name').as('name'),
    eb.ref('u.photo_path').as('photo_path'),
    relationshipTo('u.id', viewerId).as('relationship'),
  ];
}

/** The ProfileSummary of the profile whose id is `idRef`, `null` without one. Not a column of an outer `u`: the sub-select has its own. */
export function profileOf(idRef: string, viewerId: string) {
  return jsonObjectFrom(
    expressionBuilder<Database>()
      .selectFrom('profiles as u')
      .select(profileSummary(viewerId))
      .where('u.id', '=', sql.ref<string>(idRef)),
  );
}
