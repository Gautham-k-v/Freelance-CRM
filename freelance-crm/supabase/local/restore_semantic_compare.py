#!/usr/bin/env python3
"""Restore-aware semantic comparison for isolated backup verification.

Working-local installation verification remains the strict raw comparison in
verify_working_local_atomic_save_postinstall.py. This module is used only for
cross-instance restore verification. It preserves original raw fingerprints
and fails closed on unexplained catalog or privilege differences.
"""

from __future__ import annotations

import re
from collections import Counter, defaultdict

RI_TRIGGER_NAME_RE = re.compile(r"^RI_ConstraintTrigger_[ac]_[0-9]+$")
GENERATED_TRIGGER_TOKEN = "RI_ConstraintTrigger_GENERATED"

TABLE_PRIVILEGE_LETTERS = {
    "a": "INSERT",
    "r": "SELECT",
    "w": "UPDATE",
    "d": "DELETE",
    "D": "TRUNCATE",
    "x": "REFERENCES",
    "t": "TRIGGER",
    "m": "MAINTAIN",
}
DATABASE_PRIVILEGE_LETTERS = {
    "C": "CREATE",
    "T": "TEMPORARY",
    "c": "CONNECT",
}
TABLE_OWNER_PRIVILEGES = (
    "INSERT",
    "SELECT",
    "UPDATE",
    "DELETE",
    "TRUNCATE",
    "REFERENCES",
    "TRIGGER",
    "MAINTAIN",
)
DATABASE_OWNER_PRIVILEGES = ("CREATE", "TEMPORARY", "CONNECT")
DATABASE_PUBLIC_PRIVILEGES = ("CONNECT", "TEMPORARY")


class SemanticCompareError(ValueError):
    """Raised when semantic comparison cannot prove equivalence."""


def _unquote_ident(value: str) -> str:
    text = value.strip()
    if len(text) >= 2 and text[0] == '"' and text[-1] == '"':
        return text[1:-1].replace('""', '"')
    return text


def _split_acl_items(acl_text: str) -> list[str]:
    if not isinstance(acl_text, str) or len(acl_text) < 2 or acl_text[0] != "{" or acl_text[-1] != "}":
        raise SemanticCompareError("ACL text is malformed.")
    body = acl_text[1:-1]
    if body == "":
        return []
    items: list[str] = []
    current: list[str] = []
    in_quotes = False
    index = 0
    while index < len(body):
        char = body[index]
        if char == '"':
            current.append(char)
            if in_quotes and index + 1 < len(body) and body[index + 1] == '"':
                current.append('"')
                index += 2
                continue
            in_quotes = not in_quotes
            index += 1
            continue
        if char == "," and not in_quotes:
            items.append("".join(current))
            current = []
            index += 1
            continue
        current.append(char)
        index += 1
    if in_quotes:
        raise SemanticCompareError("ACL text contains an unterminated quoted identifier.")
    items.append("".join(current))
    if any(item == "" for item in items):
        raise SemanticCompareError("ACL text contains an empty entry.")
    return items


def parse_acl_text(acl_text: str, privilege_letters: dict[str, str]) -> list[dict]:
    entries: list[dict] = []
    for item in _split_acl_items(acl_text):
        if "=" not in item or "/" not in item:
            raise SemanticCompareError("ACL entry is malformed.")
        grantee_text, rest = item.split("=", 1)
        privs_text, grantor_text = rest.rsplit("/", 1)
        if not privs_text or not grantor_text:
            raise SemanticCompareError("ACL entry is missing privileges or grantor.")
        grantee = "PUBLIC" if grantee_text == "" else _unquote_ident(grantee_text)
        grantor = _unquote_ident(grantor_text)
        if not grantee or not grantor:
            raise SemanticCompareError("ACL entry has an empty role identity.")
        index = 0
        seen: set[str] = set()
        while index < len(privs_text):
            letter = privs_text[index]
            privilege = privilege_letters.get(letter)
            if privilege is None:
                raise SemanticCompareError("ACL entry contains an unsupported privilege.")
            grantable = False
            if index + 1 < len(privs_text) and privs_text[index + 1] == "*":
                grantable = True
                index += 1
            key = privilege + ("*" if grantable else "")
            if key in seen:
                raise SemanticCompareError("ACL entry contains a duplicate privilege.")
            seen.add(key)
            entries.append({
                "grantor": grantor,
                "grantee": grantee,
                "privilege": privilege,
                "grantable": grantable,
            })
            index += 1
    return canonicalize_acl_entries(entries)


def canonicalize_acl_entries(entries: list[dict]) -> list[dict]:
    normalized = []
    for entry in entries:
        if not isinstance(entry, dict):
            raise SemanticCompareError("ACL entry is malformed.")
        grantor = entry.get("grantor")
        grantee = entry.get("grantee")
        privilege = entry.get("privilege")
        grantable = entry.get("grantable")
        if not grantor or not grantee or not privilege or not isinstance(grantable, bool):
            raise SemanticCompareError("ACL entry is incomplete.")
        normalized.append({
            "grantor": str(grantor),
            "grantee": str(grantee),
            "privilege": str(privilege),
            "grantable": grantable,
        })
    normalized.sort(key=lambda item: (item["grantor"], item["grantee"], item["privilege"], item["grantable"]))
    return normalized


def default_table_acl(owner: str) -> list[dict]:
    if not owner:
        raise SemanticCompareError("Table owner is required to interpret a NULL ACL.")
    return canonicalize_acl_entries([
        {
            "grantor": owner,
            "grantee": owner,
            "privilege": privilege,
            "grantable": False,
        }
        for privilege in TABLE_OWNER_PRIVILEGES
    ])


def default_database_acl(owner: str) -> list[dict]:
    if not owner:
        raise SemanticCompareError("Database owner is required to interpret a NULL ACL.")
    entries = [
        {
            "grantor": owner,
            "grantee": "PUBLIC",
            "privilege": privilege,
            "grantable": False,
        }
        for privilege in DATABASE_PUBLIC_PRIVILEGES
    ]
    entries.extend(
        {
            "grantor": owner,
            "grantee": owner,
            "privilege": privilege,
            "grantable": False,
        }
        for privilege in DATABASE_OWNER_PRIVILEGES
    )
    return canonicalize_acl_entries(entries)


def expand_acl(acl_value: object, *, owner: str, kind: str) -> list[dict]:
    if acl_value is None:
        if kind == "table":
            return default_table_acl(owner)
        if kind == "database":
            return default_database_acl(owner)
        raise SemanticCompareError("Unsupported ACL kind.")
    if not isinstance(acl_value, str):
        raise SemanticCompareError("ACL value is not text or NULL.")
    letters = TABLE_PRIVILEGE_LETTERS if kind == "table" else DATABASE_PRIVILEGE_LETTERS
    return parse_acl_text(acl_value, letters)


def owner_map_from_rls(rls_rows: object) -> dict[tuple[str, str], str]:
    if not isinstance(rls_rows, list):
        raise SemanticCompareError("RLS snapshot is missing.")
    owners: dict[tuple[str, str], str] = {}
    for row in rls_rows:
        if not isinstance(row, dict):
            raise SemanticCompareError("RLS snapshot row is malformed.")
        schema = row.get("schema")
        table = row.get("table")
        owner = row.get("owner")
        if not schema or not table or not owner:
            raise SemanticCompareError("RLS snapshot is missing relation ownership.")
        owners[(str(schema), str(table))] = str(owner)
    return owners


def compare_table_acls(current_rows: object, baseline_rows: object, owners: dict[tuple[str, str], str]) -> None:
    if not isinstance(current_rows, list) or not isinstance(baseline_rows, list):
        raise SemanticCompareError("Table ACL snapshot is missing.")
    current = {(row.get("schema"), row.get("table")): row for row in current_rows if isinstance(row, dict)}
    baseline = {(row.get("schema"), row.get("table")): row for row in baseline_rows if isinstance(row, dict)}
    if set(current) != set(baseline) or len(current) != len(current_rows) or len(baseline) != len(baseline_rows):
        raise SemanticCompareError("Table ACL relation identity changed.")
    for key, before in baseline.items():
        after = current[key]
        owner = owners.get(key)
        if not owner:
            raise SemanticCompareError("Table ACL comparison is missing relation ownership.")
        before_acl = expand_acl(before.get("acl"), owner=owner, kind="table")
        after_acl = expand_acl(after.get("acl"), owner=owner, kind="table")
        if before_acl != after_acl:
            raise SemanticCompareError("Table privileges changed.")


def compare_column_acls(current_rows: object, baseline_rows: object) -> None:
    if not isinstance(current_rows, list) or not isinstance(baseline_rows, list):
        raise SemanticCompareError("Column ACL snapshot is missing.")
    current = {(row.get("schema"), row.get("table"), row.get("column")): row for row in current_rows if isinstance(row, dict)}
    baseline = {(row.get("schema"), row.get("table"), row.get("column")): row for row in baseline_rows if isinstance(row, dict)}
    if set(current) != set(baseline) or len(current) != len(current_rows) or len(baseline) != len(baseline_rows):
        raise SemanticCompareError("Column ACL identity changed.")
    for key, before in baseline.items():
        after = current[key]
        before_acl = before.get("acl")
        after_acl = after.get("acl")
        if before_acl is None and after_acl is None:
            continue
        if before_acl is None or after_acl is None:
            raise SemanticCompareError("Column ACL NULL semantics changed.")
        if parse_acl_text(str(before_acl), TABLE_PRIVILEGE_LETTERS) != parse_acl_text(str(after_acl), TABLE_PRIVILEGE_LETTERS):
            raise SemanticCompareError("Column privileges changed.")


def compare_columns(current_rows: object, baseline_rows: object) -> None:
    if not isinstance(current_rows, list) or not isinstance(baseline_rows, list):
        raise SemanticCompareError("Column snapshot is missing.")
    def grouped(rows: list) -> dict[tuple[str, str], list[dict]]:
        groups: dict[tuple[str, str], list[dict]] = defaultdict(list)
        for row in rows:
            if not isinstance(row, dict):
                raise SemanticCompareError("Column snapshot row is malformed.")
            schema = row.get("schema")
            table = row.get("table")
            column = row.get("column")
            number = row.get("number")
            if not schema or not table or not column or not isinstance(number, int):
                raise SemanticCompareError("Column snapshot is incomplete.")
            groups[(str(schema), str(table))].append(row)
        for key, items in groups.items():
            items.sort(key=lambda item: item["number"])
            numbers = [item["number"] for item in items]
            if numbers != sorted(numbers) or len(numbers) != len(set(numbers)):
                raise SemanticCompareError("Column ordinals are not uniquely ordered.")
            names = [item["column"] for item in items]
            if len(names) != len(set(names)):
                raise SemanticCompareError("Column names are duplicated.")
        return groups

    current = grouped(current_rows)
    baseline = grouped(baseline_rows)
    if set(current) != set(baseline):
        raise SemanticCompareError("Column relation identity changed.")
    for key, before_rows in baseline.items():
        after_rows = current[key]
        before_names = [row["column"] for row in before_rows]
        after_names = [row["column"] for row in after_rows]
        if before_names != after_names:
            raise SemanticCompareError("Visible column ordering changed.")
        for index, before in enumerate(before_rows):
            after = after_rows[index]
            if before.get("type") != after.get("type") or before.get("not_null") != after.get("not_null"):
                raise SemanticCompareError("Column type or nullability changed.")
            if before.get("column") != after.get("column"):
                raise SemanticCompareError("Visible column identity changed.")


def _normalize_generated_trigger(row: dict) -> dict:
    name = str(row.get("name") or "")
    definition = row.get("definition")
    if not isinstance(definition, str) or not definition:
        raise SemanticCompareError("Trigger definition is missing.")
    quoted = '"' + name.replace('"', '""') + '"'
    normalized = definition.replace(quoted, '"' + GENERATED_TRIGGER_TOKEN + '"')
    if name not in definition and quoted not in definition:
        raise SemanticCompareError("Generated trigger name is missing from its definition.")
    return {
        "schema": row.get("schema"),
        "table": row.get("table"),
        "enabled": row.get("enabled"),
        "internal": True,
        "constraint_name": row.get("constraint_name"),
        "definition": normalized,
    }


def _is_generated_internal_trigger(row: dict) -> bool:
    return (
        row.get("internal") is True
        and bool(row.get("constraint_name"))
        and bool(RI_TRIGGER_NAME_RE.fullmatch(str(row.get("name") or "")))
    )


def compare_triggers(current_rows: object, baseline_rows: object) -> None:
    if not isinstance(current_rows, list) or not isinstance(baseline_rows, list):
        raise SemanticCompareError("Trigger snapshot is missing.")
    def split(rows: list) -> tuple[list[dict], list[dict], list[dict]]:
        generated = []
        other_internal = []
        user_defined = []
        for row in rows:
            if not isinstance(row, dict):
                raise SemanticCompareError("Trigger snapshot row is malformed.")
            if row.get("internal") is True:
                if _is_generated_internal_trigger(row):
                    generated.append(_normalize_generated_trigger(row))
                else:
                    other_internal.append(row)
            elif row.get("internal") is False:
                user_defined.append(row)
            else:
                raise SemanticCompareError("Trigger internal flag is missing.")
        return generated, other_internal, user_defined

    current_generated, current_other, current_user = split(current_rows)
    baseline_generated, baseline_other, baseline_user = split(baseline_rows)
    if Counter(_freeze(row) for row in current_user) != Counter(_freeze(row) for row in baseline_user):
        raise SemanticCompareError("User-defined triggers changed.")
    if Counter(_freeze(row) for row in current_other) != Counter(_freeze(row) for row in baseline_other):
        raise SemanticCompareError("Unrecognized internal triggers changed.")
    if Counter(_freeze(row) for row in current_generated) != Counter(_freeze(row) for row in baseline_generated):
        raise SemanticCompareError("Internal constraint-trigger semantics changed.")


def _freeze(row: dict) -> tuple:
    return tuple(sorted((str(key), json_safe(value)) for key, value in row.items()))


def json_safe(value: object) -> str:
    if isinstance(value, (str, int, float, bool)) or value is None:
        return repr(value)
    return repr(value)


def compare_exact_rows(current_rows: object, baseline_rows: object, label: str) -> None:
    if current_rows != baseline_rows:
        raise SemanticCompareError(label + " changed.")


def compare_catalog_semantics(current: dict, baseline: dict) -> dict:
    if not isinstance(current, dict) or not isinstance(baseline, dict):
        raise SemanticCompareError("Catalog snapshot is missing.")
    required = (
        "functions", "triggers", "policies", "rls", "columns", "constraints",
        "indexes", "table_acls", "column_acls", "sequences",
    )
    missing = [key for key in required if key not in current or key not in baseline]
    if missing:
        raise SemanticCompareError("Catalog snapshot is incomplete: " + ", ".join(missing))
    owners = owner_map_from_rls(baseline.get("rls"))
    current_owners = owner_map_from_rls(current.get("rls"))
    if owners != current_owners:
        raise SemanticCompareError("Relation ownership changed.")
    compare_exact_rows(current.get("functions"), baseline.get("functions"), "Functions")
    compare_exact_rows(current.get("policies"), baseline.get("policies"), "Policies")
    compare_exact_rows(current.get("rls"), baseline.get("rls"), "RLS or owner state")
    compare_exact_rows(current.get("constraints"), baseline.get("constraints"), "Constraints")
    compare_exact_rows(current.get("indexes"), baseline.get("indexes"), "Indexes")
    compare_exact_rows(current.get("sequences"), baseline.get("sequences"), "Sequence definitions")
    compare_columns(current.get("columns"), baseline.get("columns"))
    compare_table_acls(current.get("table_acls"), baseline.get("table_acls"), owners)
    compare_column_acls(current.get("column_acls"), baseline.get("column_acls"))
    compare_triggers(current.get("triggers"), baseline.get("triggers"))
    return {"catalog_semantics_match": True}


def compare_database_metadata_semantics(current: dict, baseline: dict) -> dict:
    if not isinstance(current, dict) or not isinstance(baseline, dict):
        raise SemanticCompareError("Database metadata is missing.")
    identity_keys = (
        "database", "owner", "encoding", "collate", "ctype", "locale_provider",
        "locale", "icu_locale", "icu_rules", "collversion", "tablespace",
        "connection_limit", "role_database_settings",
    )
    for key in identity_keys:
        if current.get(key) != baseline.get(key):
            raise SemanticCompareError("Database metadata identity changed.")
    if current.get("database_settings") != baseline.get("database_settings"):
        raise SemanticCompareError("Database settings changed.")
    owner = str(baseline.get("owner") or "")
    current_owner = str(current.get("owner") or "")
    if not owner or owner != current_owner:
        raise SemanticCompareError("Database owner changed.")
    before_acl = expand_acl(baseline.get("privileges"), owner=owner, kind="database")
    after_acl = expand_acl(current.get("privileges"), owner=owner, kind="database")
    if before_acl != after_acl:
        raise SemanticCompareError("Database privileges changed.")
    before_exploded = baseline.get("database_privileges")
    after_exploded = current.get("database_privileges")
    if before_exploded is not None or after_exploded is not None:
        if not isinstance(before_exploded, list) or not isinstance(after_exploded, list):
            raise SemanticCompareError("Exploded database privileges are missing.")
        def freeze_exploded(rows: list) -> list[tuple]:
            frozen = []
            for row in rows:
                if not isinstance(row, dict) or not row.get("grantee") or not row.get("privilege") or not isinstance(row.get("grantable"), bool):
                    raise SemanticCompareError("Exploded database privilege is incomplete.")
                frozen.append((row["grantee"], row["privilege"], row["grantable"]))
            return sorted(frozen)
        if freeze_exploded(before_exploded) != freeze_exploded(after_exploded):
            raise SemanticCompareError("Exploded database privileges changed.")
        exploded_pairs = {(item[0], item[1], item[2]) for item in freeze_exploded(after_exploded)}
        parsed_pairs = {(item["grantee"], item["privilege"], item["grantable"]) for item in after_acl}
        if exploded_pairs != parsed_pairs:
            raise SemanticCompareError("Database privilege grantor evidence is inconsistent with exploded privileges.")
    return {"database_metadata_semantics_match": True}


def compare_restore_semantics(
    current_snapshot: dict,
    baseline_snapshot: dict,
    current_metadata: dict,
    baseline_metadata: dict,
) -> dict:
    catalog = compare_catalog_semantics(current_snapshot, baseline_snapshot)
    metadata = compare_database_metadata_semantics(current_metadata, baseline_metadata)
    return {
        "catalog_semantics_match": catalog["catalog_semantics_match"],
        "database_metadata_semantics_match": metadata["database_metadata_semantics_match"],
    }
