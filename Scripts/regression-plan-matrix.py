#!/usr/bin/env python3
"""Derive GitHub Actions shard offsets exclusively from the unified regression plan."""
import argparse
import json
import pathlib


def matrix_for(plan, limit=22):
    if not isinstance(plan, dict) or not plan or not isinstance(limit, int) or isinstance(limit, bool) or limit < 1:
        raise ValueError('A nonempty plan and positive shard size are required')
    offsets = list(range(0, len(plan), limit))
    if len(offsets) > 256:
        raise ValueError('Regression matrix exceeds the GitHub Actions 256-job limit')
    return {'offset': offsets, 'limit': [limit]}


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f'Duplicate regression plan key: {key}')
        result[key] = value
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('plan', type=pathlib.Path)
    parser.add_argument('--limit', type=int, default=22)
    args = parser.parse_args()
    try:
        plan = json.loads(args.plan.read_text(), object_pairs_hook=unique_pairs)
        print(json.dumps(matrix_for(plan, args.limit), separators=(',', ':')))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
