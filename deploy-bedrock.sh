#!/bin/bash

# Deployment script for AWS Bedrock AgentCore
# This script helps deploy the Oura MCP server to AWS Bedrock

set -e

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Oura MCP Server - Bedrock Deployment${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# Check if AWS CLI is installed
if ! command -v aws &> /dev/null; then
    echo -e "${RED}Error: AWS CLI is not installed${NC}"
    echo "Please install AWS CLI: https://aws.amazon.com/cli/"
    exit 1
fi

# Check if logged into AWS
if ! aws sts get-caller-identity &> /dev/null; then
    echo -e "${RED}Error: Not authenticated with AWS${NC}"
    echo "Please run 'aws configure' or set AWS credentials"
    exit 1
fi

# Get AWS Account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo -e "${GREEN}AWS Account ID: ${AWS_ACCOUNT_ID}${NC}"
echo ""

# Configuration
AWS_REGION=${AWS_REGION:-us-east-1}
ECR_REPOSITORY_NAME="oura-mcp-server"
IMAGE_TAG=${IMAGE_TAG:-latest}
BEDROCK_ROLE_NAME="BedrockAgentRole"

echo -e "${YELLOW}Configuration:${NC}"
echo "  Region: ${AWS_REGION}"
echo "  ECR Repository: ${ECR_REPOSITORY_NAME}"
echo "  Image Tag: ${IMAGE_TAG}"
echo ""

# Step 1: Create ECR repository if it doesn't exist
echo -e "${YELLOW}Step 1: Creating ECR repository...${NC}"
aws ecr describe-repositories \
    --repository-names ${ECR_REPOSITORY_NAME} \
    --region ${AWS_REGION} &> /dev/null || \
aws ecr create-repository \
    --repository-name ${ECR_REPOSITORY_NAME} \
    --region ${AWS_REGION} \
    --image-scanning-configuration scanOnPush=true

ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPOSITORY_NAME}"
echo -e "${GREEN}✓ ECR Repository ready: ${ECR_URI}${NC}"
echo ""

# Step 2: Build Docker image
echo -e "${YELLOW}Step 2: Building Docker image...${NC}"
docker build -t ${ECR_REPOSITORY_NAME}:${IMAGE_TAG} .
echo -e "${GREEN}✓ Docker image built${NC}"
echo ""

# Step 3: Login to ECR
echo -e "${YELLOW}Step 3: Logging into ECR...${NC}"
aws ecr get-login-password --region ${AWS_REGION} | \
    docker login --username AWS --password-stdin ${ECR_URI}
echo -e "${GREEN}✓ Logged into ECR${NC}"
echo ""

# Step 4: Tag and push image
echo -e "${YELLOW}Step 4: Pushing image to ECR...${NC}"
docker tag ${ECR_REPOSITORY_NAME}:${IMAGE_TAG} ${ECR_URI}:${IMAGE_TAG}
docker push ${ECR_URI}:${IMAGE_TAG}
echo -e "${GREEN}✓ Image pushed to ECR${NC}"
echo ""

# Step 5: Create IAM role for Bedrock Agent (if it doesn't exist)
echo -e "${YELLOW}Step 5: Setting up IAM role for Bedrock...${NC}"

TRUST_POLICY='{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "bedrock.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}'

# Check if role exists
if ! aws iam get-role --role-name ${BEDROCK_ROLE_NAME} &> /dev/null; then
    echo "Creating IAM role: ${BEDROCK_ROLE_NAME}"
    aws iam create-role \
        --role-name ${BEDROCK_ROLE_NAME} \
        --assume-role-policy-document "${TRUST_POLICY}"

    # Attach necessary policies
    aws iam attach-role-policy \
        --role-name ${BEDROCK_ROLE_NAME} \
        --policy-arn arn:aws:iam::aws:policy/AmazonBedrockFullAccess

    echo -e "${GREEN}✓ IAM role created${NC}"
else
    echo -e "${GREEN}✓ IAM role already exists${NC}"
fi
echo ""

# Step 6: Store Oura token in AWS Secrets Manager
echo -e "${YELLOW}Step 6: Setting up secrets...${NC}"
if [ -z "${OURA_PERSONAL_ACCESS_TOKEN}" ]; then
    echo -e "${YELLOW}Please enter your Oura Personal Access Token:${NC}"
    read -s OURA_PERSONAL_ACCESS_TOKEN
    echo ""
fi

SECRET_NAME="oura-mcp-server/token"

# Check if secret exists
if aws secretsmanager describe-secret --secret-id ${SECRET_NAME} --region ${AWS_REGION} &> /dev/null 2>&1; then
    echo "Updating existing secret..."
    aws secretsmanager update-secret \
        --secret-id ${SECRET_NAME} \
        --secret-string "{\"OURA_PERSONAL_ACCESS_TOKEN\":\"${OURA_PERSONAL_ACCESS_TOKEN}\"}" \
        --region ${AWS_REGION}
else
    echo "Creating new secret..."
    aws secretsmanager create-secret \
        --name ${SECRET_NAME} \
        --description "Oura Ring API Personal Access Token" \
        --secret-string "{\"OURA_PERSONAL_ACCESS_TOKEN\":\"${OURA_PERSONAL_ACCESS_TOKEN}\"}" \
        --region ${AWS_REGION}
fi

echo -e "${GREEN}✓ Secret stored in AWS Secrets Manager${NC}"
echo ""

# Step 7: Print next steps
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Deployment Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo -e "${YELLOW}Next Steps:${NC}"
echo ""
echo "1. Create a Bedrock Agent in the AWS Console:"
echo "   https://console.aws.amazon.com/bedrock/home?region=${AWS_REGION}#/agents"
echo ""
echo "2. Configure the MCP server with these details:"
echo "   - Server Type: Container"
echo "   - Container Image: ${ECR_URI}:${IMAGE_TAG}"
echo "   - IAM Role: arn:aws:iam::${AWS_ACCOUNT_ID}:role/${BEDROCK_ROLE_NAME}"
echo ""
echo "3. Add environment variable from Secrets Manager:"
echo "   - Secret ARN: arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${SECRET_NAME}"
echo "   - Key: OURA_PERSONAL_ACCESS_TOKEN"
echo ""
echo "4. Test your agent with queries like:"
echo "   - 'Show me my sleep data from last week'"
echo "   - 'What was my readiness score yesterday?'"
echo "   - 'How many steps did I take this month?'"
echo ""
echo -e "${GREEN}Happy health tracking!${NC}"
