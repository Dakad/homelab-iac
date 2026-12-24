#!/bin/sh
/usr/bin/security find-generic-password -a "$USER" -s "ansible-vault-prod" -w
