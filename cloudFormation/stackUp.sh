#!/bin/bash
# Brings JWT Pizza Service production back up:
#   1. starts the RDS database
#   2. creates the CloudFormation stack
#   3. waits for both
#   4. points pizza-service.desrange.click at the new load balancer (UPSERT = edit in place)
#
# Usage: ./stackUp.sh   (can be run from any folder)
set -euo pipefail

# ---- Fill these in once ------------------------------------------------------
CERT_ARN="arn:aws:acm:us-east-1:292733525441:certificate/9544c0de-9939-4fcd-883a-f59080ed64fa"
SECURITY_GROUP="sg-035779f8543d73a02"
# -----------------------------------------------------------------------------

export AWS_REGION="us-east-1"
STACK_NAME="jwtpizzaservice"
SERVICE_NAME="jwt-pizza-service"
DB_CLUSTER="jwt-pizza-service-db"
TEMPLATE_URL="https://cf-templates-21sy63d1jsfi-us-east-1.s3.us-east-1.amazonaws.com/2026-11-12T003540.082Z4ov-cloudFormationTemplate.json"
HOSTED_ZONE_ID="Z060409020ZV5HJCO67CR"
RECORD_NAME="pizza-service.desrange.click"

echo "Looking up VPC and subnets..."
VPC_ID=$(aws ec2 describe-vpcs --query 'Vpcs[0].VpcId' --output text)
SUBNETS=$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'Subnets[].SubnetId' --output text | tr '\t' ',')
echo "  VPC: $VPC_ID"
echo "  Subnets: $SUBNETS"
# The CLI uses commas to separate parameter fields, so commas inside the
# subnet list must be escaped as \,
SUBNETS_ESCAPED=${SUBNETS//,/\\,}

echo "Starting database $DB_CLUSTER..."
DB_STATUS=$(aws rds describe-db-clusters --db-cluster-identifier "$DB_CLUSTER" \
  --query 'DBClusters[0].Status' --output text)
if [ "$DB_STATUS" = "stopped" ]; then
  aws rds start-db-cluster --db-cluster-identifier "$DB_CLUSTER" > /dev/null
  echo "  Start requested."
else
  echo "  Database is already '$DB_STATUS', not starting it."
fi

echo "Creating stack $STACK_NAME..."
aws cloudformation create-stack \
  --stack-name "$STACK_NAME" \
  --template-url "$TEMPLATE_URL" \
  --parameters \
    "ParameterKey=ServiceName,ParameterValue=$SERVICE_NAME" \
    "ParameterKey=CertificateArn,ParameterValue=$CERT_ARN" \
    "ParameterKey=VpcID,ParameterValue=$VPC_ID" \
    "ParameterKey=SubnetIDs,ParameterValue=$SUBNETS_ESCAPED" \
    "ParameterKey=SecurityGroupIDs,ParameterValue=$SECURITY_GROUP" \
  > /dev/null

echo "Waiting for the database to be available..."
until [ "$(aws rds describe-db-clusters --db-cluster-identifier "$DB_CLUSTER" \
  --query 'DBClusters[0].Status' --output text)" = "available" ]; do
  sleep 20
done
echo "  Database is available."

echo "Waiting for the stack to finish (usually 3-10 minutes)..."
aws cloudformation wait stack-create-complete --stack-name "$STACK_NAME"
echo "  Stack is CREATE_COMPLETE."

echo "Updating DNS record $RECORD_NAME..."
LB_DNS=$(aws elbv2 describe-load-balancers --names "$SERVICE_NAME" \
  --query 'LoadBalancers[0].DNSName' --output text)
aws route53 change-resource-record-sets \
  --hosted-zone-id "$HOSTED_ZONE_ID" \
  --change-batch "{
    \"Changes\": [{
      \"Action\": \"UPSERT\",
      \"ResourceRecordSet\": {
        \"Name\": \"$RECORD_NAME\",
        \"Type\": \"CNAME\",
        \"TTL\": 300,
        \"ResourceRecords\": [{ \"Value\": \"$LB_DNS\" }]
      }
    }]
  }" > /dev/null
echo "  $RECORD_NAME -> $LB_DNS"

echo ""
echo "Done! In a minute or two, check:"
echo "  curl https://$RECORD_NAME/api/order/menu"
