#!/bin/bash
# Tears down JWT Pizza Service production:
#   1. deletes the CloudFormation stack
#   2. stops the RDS database
# The pizza-service DNS record is left in place; stackUp.sh updates it next time.
#
# Usage: ./stackDown.sh
set -euo pipefail

export AWS_REGION="us-east-1"
STACK_NAME="jwtpizzaservice"
DB_CLUSTER="jwt-pizza-service-db"

echo "Deleting stack $STACK_NAME..."
aws cloudformation delete-stack --stack-name "$STACK_NAME"
aws cloudformation wait stack-delete-complete --stack-name "$STACK_NAME"
echo "  Stack deleted."

echo "Stopping database $DB_CLUSTER..."
DB_STATUS=$(aws rds describe-db-clusters --db-cluster-identifier "$DB_CLUSTER" \
  --query 'DBClusters[0].Status' --output text)
if [ "$DB_STATUS" = "available" ]; then
  aws rds stop-db-cluster --db-cluster-identifier "$DB_CLUSTER" > /dev/null
  echo "  Stop requested. (AWS restarts stopped databases automatically after 7 days.)"
else
  echo "  Database is '$DB_STATUS', not stopping it."
fi

echo "Done!"
