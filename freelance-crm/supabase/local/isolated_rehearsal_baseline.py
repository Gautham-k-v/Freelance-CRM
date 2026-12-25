#!/usr/bin/env python3
"""Isolated-instance raw baseline capture and strict within-instance comparison.

Cross-instance restore verification uses semantic comparison against the
working-local captured baseline. After that succeeds, rehearsal comparisons
use the isolated instance's own raw baseline.
"""

from __future__ import annotations


class IsolatedBaselineError(ValueError):
    """Raised when an isolated raw baseline cannot be bound or reused safely."""


def bind_isolated_raw_baseline(catalog: dict, snapshot: dict, fingerprints: dict, resource: dict, verifier) -> dict:
    metadata = catalog.get("database_metadata")
    if not isinstance(metadata, dict):
        raise IsolatedBaselineError("Isolated raw baseline metadata is missing.")
    identity = {
        "rehearsal_id": resource.get("rehearsal_id"),
        "container": resource.get("container"),
        "container_id": resource.get("container_id"),
        "volume": resource.get("volume"),
        "network": resource.get("network"),
        "image_id": resource.get("image_id"),
    }
    if not all(identity.values()):
        raise IsolatedBaselineError("Isolated raw baseline resource identity is incomplete.")
    return {
        "identity": identity,
        "catalog_snapshot": snapshot,
        "catalog_fingerprint": verifier.catalog_fingerprint_from_snapshot(snapshot),
        "relation_fingerprints": fingerprints,
        "data_fingerprint": verifier.data_fingerprint_from_relations(fingerprints),
        "application_fingerprint": verifier.canonical_sha256(verifier.group_fingerprints(fingerprints, "application")),
        "auth_fingerprint": verifier.canonical_sha256(verifier.group_fingerprints(fingerprints, "auth")),
        "storage_fingerprint": verifier.canonical_sha256(verifier.group_fingerprints(fingerprints, "storage")),
        "sequence_state": {
            f"{row.get('schema')}.{row.get('name')}": {
                "last_value": int(row.get("last_value")) if row.get("last_value") is not None else None,
                "is_called": row.get("is_called"),
            }
            for row in catalog.get("sequences") or []
        },
        "database_metadata": metadata,
        "database_metadata_fingerprint": verifier.database_metadata_fingerprint(metadata),
        "extension_inventory": catalog.get("extensions") or [],
    }


def require_same_instance(baseline: dict, resource: dict) -> None:
    identity = (baseline or {}).get("identity") or {}
    expected = {
        "rehearsal_id": resource.get("rehearsal_id"),
        "container": resource.get("container"),
        "container_id": resource.get("container_id"),
        "volume": resource.get("volume"),
        "network": resource.get("network"),
        "image_id": resource.get("image_id"),
    }
    if identity != expected:
        raise IsolatedBaselineError("Isolated raw baseline cannot be reused across different instances.")


def evidence_for_isolated_instance(original_evidence: dict, baseline: dict, resource: dict) -> dict:
    require_same_instance(baseline, resource)
    evidence = dict(original_evidence)
    evidence["baseline_catalog_snapshot"] = baseline["catalog_snapshot"]
    evidence["baseline_catalog_fingerprint"] = baseline["catalog_fingerprint"]
    evidence["baseline_relation_fingerprints"] = baseline["relation_fingerprints"]
    evidence["baseline_data_fingerprint"] = baseline["data_fingerprint"]
    evidence["baseline_application_fingerprint"] = baseline["application_fingerprint"]
    evidence["baseline_auth_fingerprint"] = baseline["auth_fingerprint"]
    evidence["baseline_storage_fingerprint"] = baseline["storage_fingerprint"]
    evidence["baseline_sequence_state"] = baseline["sequence_state"]
    evidence["baseline_database_metadata_fingerprint"] = baseline["database_metadata_fingerprint"]
    evidence["baseline_extension_inventory"] = baseline["extension_inventory"]
    evidence["_isolated_raw_baseline"] = True
    return evidence
