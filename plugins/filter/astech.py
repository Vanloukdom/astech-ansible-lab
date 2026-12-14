# -*- coding: utf-8 -*-
"""Filtres Jinja2 maison du projet AS-Tech.

Un plugin de filtre est une classe FilterModule dont la méthode filters()
renvoie un dictionnaire {nom_du_filtre: fonction_python}.
Ansible le charge grâce à "filter_plugins = plugins/filter" dans ansible.cfg.

Exemples :
    {{ 'astech-dev' | astech_instance_names(3) }}  → ['astech-dev-1', 'astech-dev-2', 'astech-dev-3']
    {{ 7 | astech_clamp(2, 5) }}                     → 5
"""

from __future__ import absolute_import, division, print_function

__metaclass__ = type

from ansible.errors import AnsibleFilterError


def astech_instance_names(prefix, count):
    """Génère les noms des instances : <prefix>-1 ... <prefix>-<count>."""
    try:
        count = int(count)
    except (TypeError, ValueError):
        raise AnsibleFilterError("astech_instance_names : count doit être un entier, reçu %r" % count)
    if count < 0:
        raise AnsibleFilterError("astech_instance_names : count doit être >= 0")
    return ["%s-%d" % (prefix, i) for i in range(1, count + 1)]


def astech_clamp(value, minimum, maximum):
    """Borne une valeur entre minimum et maximum (inclus)."""
    value, minimum, maximum = int(value), int(minimum), int(maximum)
    if minimum > maximum:
        raise AnsibleFilterError("astech_clamp : minimum (%d) > maximum (%d)" % (minimum, maximum))
    return max(minimum, min(value, maximum))


class FilterModule(object):
    """Point d'entrée lu par Ansible."""

    def filters(self):
        return {
            "astech_instance_names": astech_instance_names,
            "astech_clamp": astech_clamp,
        }
